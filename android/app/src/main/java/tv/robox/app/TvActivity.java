package tv.robox.app;

import android.app.AlertDialog;
import android.content.Context;
import android.graphics.Color;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import androidx.media3.exoplayer.DecoderCounters;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlaybackException;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Handler;
import android.os.LocaleList;
import android.os.Looper;
import android.os.SystemClock;
import android.system.Os;
import android.text.InputType;
import android.view.KeyEvent;
import android.view.Gravity;
import android.view.Surface;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.BaseInputConnection;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.FrameLayout;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.android.TransparencyMode;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Map;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;

public final class TvActivity extends FlutterActivity {
    private MethodChannel bus;
    private FlutterEngine engine;
    private ExoPlayer player;
    private TextureRegistry.SurfaceTextureEntry entry;
    private Surface surface;
    private static final long NATIVE_VIDEO = -2;
    private VideoSurface video;
    private boolean firstFrame;
    private MediaSession session;
    private UiCues cues;
    private PosterStore posters;
    private AudioManager audio;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private boolean preview, ready, desired, foreground, audioHeld;
    private int token, startAt;
    private int lastTick;
    private long stalledSince, observedPosition;
    private PlaybackEvidence evidence;
    // Device-local, opt-in lab telemetry. Do not log URLs, headers or user input.
    private boolean tracing() {
        return android.util.Log.isLoggable("roboxEvidence", android.util.Log.DEBUG);
    }
    private void trace(String event) {
        if (tracing())
            android.util.Log.d("roboxEvidence","token="+token+" preview="+preview+" "+event);
    }
    private void traceFrames(Object args) {
        if (!tracing() || !(args instanceof Map)) return;
        Map<?,?> fields = (Map<?,?>) args;
        Object kind = fields.get("kind");
        if (!"scroll".equals(kind) && !"playback".equals(kind) && !"other".equals(kind)) return;
        StringBuilder message = new StringBuilder("frames kind=").append(kind);
        for (String key : new String[]{"count", "overBudget", "p95BuildUs", "p95RasterUs", "budgetUs"}) {
            Object value = fields.get(key);
            if (!(value instanceof Integer || value instanceof Long) || ((Number)value).longValue() < 0) return;
            message.append(' ').append(key).append('=').append(value);
        }
        trace(message.toString());
    }
    // Reuse Media3 events for VOD ranking. No per-frame polling or network telemetry.
    private final class PlaybackEvidence implements AnalyticsListener {
        final long openedMs;
        final boolean live;
        long firstFrameMs = -1, bufferingSince = -1, rebufferMs, reportedDrops, previousDrops;
        int rebufferCount;
        boolean played, penalized;
        DecoderCounters video;

        PlaybackEvidence(long openedMs, boolean live) {
            this.openedMs = openedMs;
            this.live = live;
        }
        void firstFrame(VideoSize size) {
            if (firstFrameMs >= 0) return;
            firstFrameMs = SystemClock.elapsedRealtime() - openedMs;
            trace("render "+size.width+"x"+size.height+" firstFrameMs="+firstFrameMs);
            if (!live && !preview) emit("quality", Arrays.asList(token, firstFrameMs));
        }
        @Override public void onIsPlayingChanged(EventTime event, boolean playing) {
            if (playing) played = true;
        }
        @Override public void onPlayWhenReadyChanged(EventTime event, boolean play, int reason) {
            if (!play) interrupt();
        }
        @Override public void onPlaybackStateChanged(EventTime event, int state) {
            if (state != Player.STATE_BUFFERING) {
                endBuffering();
            } else if (played && bufferingSince < 0) {
                bufferingSince = SystemClock.elapsedRealtime();
                rebufferCount++;
            }
        }
        // Do not count initial preparation, paused time, or buffering caused by a user seek.
        void interrupt() {
            endBuffering();
            played = false;
        }
        void endBuffering() {
            if (bufferingSince < 0) return;
            long duration = SystemClock.elapsedRealtime() - bufferingSince;
            rebufferMs += duration;
            bufferingSince = -1;
            if (rebufferCount >= 2 || rebufferMs >= 3000) penalize();
            trace("rebuffer count="+rebufferCount+" durationMs="+duration);
        }
        void penalize() {
            if (this != evidence || preview || live || penalized || !desired || !foreground) return;
            penalized = true;
            emit("quality", Arrays.asList(token, -1));
        }
        @Override public void onDroppedVideoFrames(EventTime event, int count, long elapsedMs) {
            if (this != evidence || player == null) return;
            reportedDrops += count;
            if (count >= 50 && player.getPlaybackParameters().speed == 1f) penalize();
            trace("dropped count="+count+" elapsedMs="+elapsedMs);
        }
        @Override public void onVideoEnabled(EventTime event, DecoderCounters counters) {
            video = counters;
        }
        @Override public void onVideoDisabled(EventTime event, DecoderCounters counters) {
            counters.ensureUpdated();
            previousDrops += counters.droppedBufferCount;
            if (video == counters) video = null;
        }
        void finish() {
            endBuffering();
            // A short preview can end before Media3 reports a full batch of dropped frames.
            if (video != null) video.ensureUpdated();
            long counted = previousDrops + (video == null ? 0 : video.droppedBufferCount);
            trace("summary firstFrameMs="+firstFrameMs+" droppedFrames="+Math.max(reportedDrops, counted)
                    +" rebufferCount="+rebufferCount+" rebufferMs="+rebufferMs
                    +" elapsedMs="+(SystemClock.elapsedRealtime()-openedMs)+" live="+live);
        }
    }
    private final AudioManager.OnAudioFocusChangeListener audioListener = change -> {
        if (change < 0 && !preview && player != null) suspend();
    };

    private void emit(String method, Object value) {
        if (bus != null) bus.invokeMethod(method, value);
    }
    private void key(String k) { if (foreground) emit("key", k); }

    // Keep Flutter controls above the video. Dart only exposes the surface after first frame.
    @Override public TransparencyMode getTransparencyMode() { return TransparencyMode.transparent; }

    private static final class VideoSurface extends SurfaceView {
        private float aspect;
        VideoSurface(Context context) { super(context); }
        void resize(VideoSize size) {
            float next = size.width * size.pixelWidthHeightRatio / size.height;
            if (next > 0 && aspect != next) { aspect = next; requestLayout(); }
        }
        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int w = MeasureSpec.getSize(widthSpec), h = MeasureSpec.getSize(heightSpec);
            if (aspect > 0) {
                if (w > h * aspect) w = Math.round(h * aspect);
                else h = Math.round(w / aspect);
            }
            setMeasuredDimension(w, h);
        }
    }

    private void removeVideo() {
        if (video == null) return;
        if (video.getParent() instanceof FrameLayout) ((FrameLayout)video.getParent()).removeView(video);
        video = null;
    }
    private void attachTexture(ExoPlayer p) {
        entry = engine.getRenderer().createSurfaceTexture();
        VideoSize size = p.getVideoSize();
        if (size.width > 0 && size.height > 0) entry.surfaceTexture().setDefaultBufferSize(size.width,size.height);
        surface = new Surface(entry.surfaceTexture());
        p.setVideoSurface(surface);
        removeVideo();
        trace("output=texture");
    }
    private final Runnable fallbackTexture = () -> {
        if (video == null || firstFrame || !ready || !desired || !foreground) return;
        try {
            attachTexture(player);
            sendReady(player);
        } catch (RuntimeException e) { fail("VIDEO_OUTPUT"); }
    };

    @Override public void configureFlutterEngine(FlutterEngine f) {
        super.configureFlutterEngine(f);
        getWindow().setBackgroundDrawable(new android.graphics.drawable.ColorDrawable(Color.BLACK));
        engine = f;
        try { cues=new UiCues(this,()->foreground&&(player==null||preview)); }catch(RuntimeException ignored){}
        posters=new PosterStore(getCacheDir());
        trace("posterLimit="+posters.capacity());
        audio = (AudioManager)getSystemService(Context.AUDIO_SERVICE);
        session = new MediaSession(this, "robox");
        session.setCallback(new MediaSession.Callback() {
            @Override public void onPlay(){ key("play"); }
            @Override public void onPause(){ key("pause"); }
            @Override public void onFastForward(){ key("ff"); }
            @Override public void onRewind(){ key("rw"); }
            @Override public void onSkipToNext(){ key("next"); }
            @Override public void onSkipToPrevious(){ key("prev"); }
            @Override public void onStop(){ key("stop"); }
        });
        bus = new MethodChannel(f.getDartExecutor().getBinaryMessenger(), "robox/tv");
        bus.setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "lowRam": result.success(getSystemService(android.app.ActivityManager.class).isLowRamDevice()); return;
                    case "observeFrames": result.success(tracing()); return;
                    case "frames": traceFrames(call.arguments); break;
                    case "cue":
                        try {
                            if(cues!=null){
                                String sound=(String)call.arguments;
                                if("quiet".equals(sound))cues.quiet();else cues.play(sound);
                            }
                        }catch(RuntimeException ignored){}
                        break;
                    case "speed":
                        if((int)call.argument("id")==token)speed((int)call.argument("rate"));
                        break;
                    case "cancelPosters": posters.cancel(Boolean.TRUE.equals(call.arguments)); break;
                    case "cancelPoster": posters.cancel((int)call.arguments); break;
                    case "poster":
                        String u=call.argument("url");
                        if(u==null||!(u.startsWith("https://")||u.startsWith("http://"))){
                            result.success(null);return;
                        }
                        posters.fetch(call.argument("id"),u,call.argument("agent"),call.argument("ref"),
                                Boolean.TRUE.equals(call.argument("upgrade")),Boolean.TRUE.equals(call.argument("prefetch")),bytes->ui.post(()->{
                            if (isDestroyed())return;
                            if (posters.hits.get()>0)trace("diskPosterHits="+posters.hits.get());
                            result.success(bytes);
                        }));
                        return;
                    case "open": open(call); break;
                    case "close": closeVideo(); break;
                    case "playing": setPlaying((boolean) call.arguments); break;
                    case "seek":
                        startAt = (int) call.arguments;
                        if (ready) seek(startAt);
                        break;
                    case "read": result.success(getPreferences(MODE_PRIVATE).getString("tv","{}")); return;
                    case "save": getPreferences(MODE_PRIVATE).edit().putString("tv",(String)call.arguments).apply(); break;
                    case "readSubscriptions": subscriptions(null, result); return;
                    case "saveSubscriptions":
                        if (call.arguments instanceof String) subscriptions((String)call.arguments, result);
                        else result.error("subscriptions", "订阅数据无效", null);
                        return;
                    case "search": search((String)call.arguments,result,false); return;
                    case "address": search((String)call.arguments,result,true); return;
                    case "lanAddress":
                    case "setupQr":
                        SUBSCRIPTIONS.execute(() -> {
                            try {
                                Object value = "lanAddress".equals(call.method)
                                        ? lanAddress() : QrImage.png((String)call.arguments);
                                ui.post(() -> result.success(value));
                            } catch (Exception e) {
                                ui.post(() -> result.error("setup", "扫码配置暂不可用", null));
                            }
                        });
                        return;
                    case "exit": finish(); break;
                    default: result.notImplemented(); return;
                }
                result.success(null);
            } catch (Exception e) {
                // open reports synchronous failures through its own result. Unrelated
                // platform calls must not terminate playback or trigger a source switch.
                if ("open".equals(call.method)) closeVideo();
                result.error("tv", e.getClass().getSimpleName(), null);
            }
        });
    }
    private String lanAddress() {
        ConnectivityManager cm = getSystemService(ConnectivityManager.class);
        Network network = cm.getActiveNetwork();
        if (network == null) return null;
        NetworkCapabilities cap = cm.getNetworkCapabilities(network);
        if (cap == null || !(cap.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                || cap.hasTransport(NetworkCapabilities.TRANSPORT_WIFI))) return null;
        LinkProperties link = cm.getLinkProperties(network);
        if (link == null) return null;
        for (LinkAddress entry : link.getLinkAddresses()) {
            java.net.InetAddress addr = entry.getAddress();
            if (addr instanceof java.net.Inet4Address && addr.isSiteLocalAddress())
                return addr.getHostAddress();
        }
        return null;
    }

    // One queue across activity recreation keeps reads ordered after pending saves.
    private static final Executor SUBSCRIPTIONS = Executors.newSingleThreadExecutor();
    private void subscriptions(String json, MethodChannel.Result result) {
        Context app = getApplicationContext();
        SUBSCRIPTIONS.execute(() -> {
            try {
                File directory = app.getNoBackupFilesDir();
                if (directory == null || !directory.isDirectory()) throw new IOException();
                File store = new File(directory, "subscriptions.json");
                if (json == null) {
                    result.success(readSubscriptions(store));
                } else {
                    writeSubscriptions(store, json);
                    result.success(true);
                }
            } catch (Exception ignored) {
                result.error("subscriptions", json == null ? "订阅读取失败" : "订阅保存失败", null);
            }
        });
    }
    private static String readSubscriptions(File store) throws IOException {
        if (!store.exists()) return null;
        try (RandomAccessFile input = new RandomAccessFile(store, "r")) {
            byte[] data = new byte[Math.toIntExact(input.length())];
            input.readFully(data);
            return new String(data, StandardCharsets.UTF_8);
        }
    }
    private static void writeSubscriptions(File store, String json) throws IOException, android.system.ErrnoException {
        // Never truncate the last saved subscriptions if storage runs out or the app stops.
        File pending = new File(store.getParentFile(), "subscriptions.tmp");
        try {
            try (FileOutputStream out = new FileOutputStream(pending)) {
                out.write(json.getBytes(StandardCharsets.UTF_8));
                out.getFD().sync();
            }
            Os.rename(pending.getPath(), store.getPath());
        } finally {
            pending.delete();
        }
    }
    private static boolean composing(EditText edit) {
        int start = BaseInputConnection.getComposingSpanStart(edit.getText());
        return start >= 0 && BaseInputConnection.getComposingSpanEnd(edit.getText()) > start;
    }
    private void search(String old, MethodChannel.Result reply,boolean address) {
        // The IME may have committed the word by the time the editor receives Enter.
        final long[] compositionKey = {-1};
        final EditText edit = new EditText(this) {
            @Override public boolean onKeyPreIme(int code,KeyEvent event){
                if (!address && (code == KeyEvent.KEYCODE_BACK || code == KeyEvent.KEYCODE_ENTER ||
                        code == KeyEvent.KEYCODE_NUMPAD_ENTER || code == KeyEvent.KEYCODE_DPAD_CENTER)) {
                    if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0)
                        compositionKey[0] = composing(this) ? event.getDownTime() : -1;
                    if (compositionKey[0] == event.getDownTime())
                        return super.onKeyPreIme(code, event);
                }
                if(code==KeyEvent.KEYCODE_BACK && event.getAction()==KeyEvent.ACTION_UP){
                    clearFocus();
                    if(inputDialog!=null) inputDialog.dismiss();
                    return true;
                }
                return super.onKeyPreIme(code,event);
            }
        };
        edit.setPadding(36,22,36,22);
        if (address) {
            edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        } else {
            edit.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_NORMAL);
            edit.setImeHintLocales(LocaleList.forLanguageTags("zh-CN,en-US"));
        }
        edit.setSingleLine(true);
        edit.setHint(address?"订阅地址":"片名");
        edit.setText(old);
        edit.selectAll();
        edit.setTextSize(18);
        edit.setHintTextColor(Color.LTGRAY);
        edit.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0xffe50914));
        edit.setTextColor(Color.WHITE);
        edit.setImeOptions(EditorInfo.IME_ACTION_SEARCH | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
        final boolean[] applied = {false};
        final AlertDialog dialog = new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert)
            .setTitle(address?"订阅地址":"搜索影片").setView(edit)
            .setPositiveButton(address?"连接":"搜索", (d, i) -> applied[0] = true)
            .setNegativeButton("取消",null).create();
        edit.setOnEditorActionListener((v,id,event) -> {
            // Confirming a candidate and submitting the search are separate actions.
            if (!address && (composing(edit) || (event != null &&
                    (event.getDownTime() == compositionKey[0] ||
                            event.getAction() != KeyEvent.ACTION_DOWN || event.getRepeatCount() > 0)))) {
                return true;
            }
            if (id == EditorInfo.IME_ACTION_SEARCH || id == EditorInfo.IME_ACTION_DONE ||
                (event != null && (event.getKeyCode() == KeyEvent.KEYCODE_ENTER ||
                        (!address && event.getKeyCode() == KeyEvent.KEYCODE_NUMPAD_ENTER)) &&
                        event.getAction() == KeyEvent.ACTION_DOWN)) {
                applied[0] = true;
                dialog.dismiss();
                return true;
            }
            return false;
        });
        inputDialog=dialog;
        dialog.setOnDismissListener(d -> { inputDialog=null; reply.success(applied[0] ? edit.getText().toString().trim() : null); });
        dialog.getWindow().setGravity(android.view.Gravity.TOP | android.view.Gravity.CENTER_HORIZONTAL);
        WindowManager.LayoutParams lp = dialog.getWindow().getAttributes();
        lp.y = (int)(20*getResources().getDisplayMetrics().density);
        dialog.getWindow().setAttributes(lp);
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE |
            WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        edit.requestFocus();
        dialog.show();
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setTextColor(Color.WHITE);
        dialog.getButton(AlertDialog.BUTTON_NEGATIVE).setTextColor(Color.WHITE);
    }
    private void open(io.flutter.plugin.common.MethodCall call) throws Exception {
        String url = call.argument("url");
        Map<String,String> headers = call.argument("headers");
        boolean silent = call.argument("preview"), live = Boolean.TRUE.equals(call.argument("live"));
        boolean hls = Boolean.TRUE.equals(call.argument("hls"));
        Integer maxHeight = call.argument("maxHeight");
        // A delayed preview resolution can arrive after onPause or an input dialog took focus.
        if (silent && (!foreground || !hasWindowFocus())) return;
        long openedMs = SystemClock.elapsedRealtime();
        closeVideo();
        token = call.argument("id");
        preview = silent;
        lastTick = -2000;
        boolean vod = !live && !silent;
        if (vod || tracing()) evidence = new PlaybackEvidence(openedMs, live);
        if(url==null||!(url.startsWith("https://")||url.startsWith("http://")))throw new IllegalArgumentException();
        trace("opening network");
        desired = foreground;
        startAt = call.argument("at");
        androidx.media3.datasource.DefaultHttpDataSource.Factory http =
                new androidx.media3.datasource.DefaultHttpDataSource.Factory()
                    .setConnectTimeoutMs(8500).setReadTimeoutMs(12000);
        if(headers!=null)http.setDefaultRequestProperties(headers);
        androidx.media3.datasource.DefaultDataSource.Factory data =
                new androidx.media3.datasource.DefaultDataSource.Factory(this,http);
        ExoPlayer.Builder builder = new ExoPlayer.Builder(this,
                new DefaultRenderersFactory(this).setEnableDecoderFallback(true))
                .setMediaSourceFactory(new androidx.media3.exoplayer.source.DefaultMediaSourceFactory(data));
        if (vod) {
            DefaultTrackSelector selector = new DefaultTrackSelector(this);
            DefaultTrackSelector.Parameters.Builder params = selector.buildUponParameters()
                    .setExceedRendererCapabilitiesIfNecessary(false);
            if (maxHeight != null) {
                // A new URL may only have a single compatible 4K rendition.
                // A same-URL retry must stay below the failed rendition.
                params.setPreferredVideoMimeType(MimeTypes.VIDEO_H264)
                        .setMaxVideoSize(maxHeight == 720 ? 1280 : 1920, maxHeight)
                        .setExceedVideoConstraintsIfNecessary(!Boolean.TRUE.equals(call.argument("sameMedia")));
            }
            selector.setParameters(params);
            builder.setTrackSelector(selector);
        }
        ExoPlayer p = builder.build();
        player = p;
        if (evidence != null) p.addAnalyticsListener(evidence);
        p.setAudioAttributes(new androidx.media3.common.AudioAttributes.Builder()
                .setUsage(androidx.media3.common.C.USAGE_MEDIA)
                .setContentType(androidx.media3.common.C.AUDIO_CONTENT_TYPE_MOVIE).build(),false);
        if(silent) {
            // Muting alone still selects, downloads and decodes a separate audio rendition.
            p.setTrackSelectionParameters(p.getTrackSelectionParameters().buildUpon()
                    .setTrackTypeDisabled(androidx.media3.common.C.TRACK_TYPE_AUDIO, true).build());
            p.setVolume(0f);
        }
        if (silent) attachTexture(p);
        else {
            try {
                FrameLayout content = findViewById(android.R.id.content);
                video = new VideoSurface(this);
                content.addView(video,0,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
                p.setVideoSurfaceView(video);
                trace("output=surface");
            } catch (RuntimeException e) { attachTexture(p); }
        }
        MediaItem.Builder media=new MediaItem.Builder().setUri(url);
        if(hls || url.toLowerCase(java.util.Locale.ROOT).contains(".m3u8"))
            media.setMimeType(androidx.media3.common.MimeTypes.APPLICATION_M3U8);
        p.addListener(new Player.Listener(){
            Tracks tracks = Tracks.EMPTY;
            @Override public void onTracksChanged(Tracks available) {
                if (!vod || player != p || available.isEmpty()) return;
                tracks = available;
                if (available.containsType(C.TRACK_TYPE_VIDEO) && !available.isTypeSelected(C.TRACK_TYPE_VIDEO)) {
                    for (Tracks.Group group : available.getGroups()) {
                        if (group.getType() != C.TRACK_TYPE_VIDEO) continue;
                        fail("ERROR_CODE_DECODING_FORMAT_UNSUPPORTED", 0, group.getTrackFormat(0));
                        return;
                    }
                }
            }
            @Override public void onPlayerError(PlaybackException e) {
                if (player != p) return;
                Format format = e instanceof ExoPlaybackException ? ((ExoPlaybackException)e).rendererFormat : null;
                if (vod && e.getErrorCodeName().startsWith("ERROR_CODE_DECOD") && format != null
                        && MimeTypes.isVideo(format.sampleMimeType)) {
                    fail(e.getErrorCodeName(), lowerVariant(tracks, format), format);
                } else if (vod && format != null && MimeTypes.isAudio(format.sampleMimeType)) {
                    fail("AUDIO_" + e.getErrorCodeName());
                } else fail(e.getErrorCodeName());
            }
            @Override public void onVideoSizeChanged(VideoSize size){
                if(player!=p||size.width==0||size.height==0)return;
                if(video!=null)video.resize(size);
                else if(entry!=null)entry.surfaceTexture().setDefaultBufferSize(size.width,size.height);
                if(ready)sendReady(p);
            }
            @Override public void onRenderedFirstFrame(){
                if(player!=p)return;
                firstFrame=true;
                ui.removeCallbacks(fallbackTexture);
                if(evidence!=null)evidence.firstFrame(p.getVideoSize());
                emit("render",token);
            }
            @Override public void onPlaybackStateChanged(int state){
                if(player!=p)return;
                if(state==Player.STATE_ENDED){emit("end",token);closeVideo();return;}
                if(state!=Player.STATE_READY||ready)return;
                if (vod && !p.getCurrentTracks().isTypeSelected(C.TRACK_TYPE_VIDEO)) {
                    fail("NO_VIDEO_TRACK");
                    return;
                }
                ready=true;
                trace("ready durationMs="+p.getDuration());
                sendReady(p);
                setPlaying(desired);
                if(!preview)ui.postDelayed(ticker,400);
            }
        });
        if (live) p.setMediaItem(media.build());
        else p.setMediaItem(media.build(),Math.max(0,startAt));
        p.prepare();
    }
    private void sendReady(ExoPlayer p){
        VideoSize size=p.getVideoSize();
        emit("ready",Arrays.asList(token,video!=null?NATIVE_VIDEO:entry.id(),size.width,size.height,Math.max(0L,p.getDuration())));
    }
    // Only retry the same URL if the manifest actually offers a lower, decodable video.
    private static int lowerVariant(Tracks tracks, Format failed) {
        int best = 0;
        for (Tracks.Group group : tracks.getGroups()) {
            if (group.getType() != C.TRACK_TYPE_VIDEO) continue;
            for (int i = 0; i < group.length; i++) {
                Format f = group.getTrackFormat(i);
                if (!group.isTrackSupported(i) || f.height <= 0 || f.width <= 0) continue;
                if (f.width > 1920 || f.height > 1080) continue;
                boolean hd = f.width <= 1280 && f.height <= 720;
                if (failed.height > (hd ? 720 : 1080) || failed.width > (hd ? 1280 : 1920))
                    best = Math.max(best, hd ? 720 : 1080);
            }
        }
        return best;
    }
    private void fail(String code) { fail(code, 0, null); }
    private void fail(String code, int lower, Format format) {
        trace("error "+code);
        if (format == null) emit("failed",Arrays.asList(token,code));
        else emit("failed", Arrays.asList(token,code,lower,format.sampleMimeType,format.width,format.height));
        closeVideo();
    }
    private void seek(int at){
        stalledSince = 0;
        if (evidence != null) evidence.interrupt();
        trace("seekMs="+at);
        lastTick = -2000;
        player.seekTo(Math.max(0,Math.min((long)at,player.getDuration()-120)));
    }
    private void speed(int requested){
        if(player==null||!ready||preview)return;
        float rate=desired&&foreground&&(requested==2||requested==4||requested==8)?requested:1f;
        if(player.getPlaybackParameters().speed==rate)return;
        // Avoid real-time audio stretching and the audio clock at trick-play speeds.
        if((rate>=4)!=(player.getPlaybackParameters().speed>=4)){
            player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                    .setTrackTypeDisabled(androidx.media3.common.C.TRACK_TYPE_AUDIO,rate>=4).build());
            trace("audioTrack="+(rate>=4?"off":"on"));
        }
        player.setPlaybackSpeed(rate);
        trace("speed="+player.getPlaybackParameters().speed+" atMs="+player.getCurrentPosition());
        if(session!=null&&desired&&session.getController().getPlaybackState()!=null)
            session.setPlaybackState(new PlaybackState.Builder(session.getController().getPlaybackState())
                .setState(PlaybackState.STATE_PLAYING,player.getCurrentPosition(),rate).build());
    }
    private final Runnable ticker = new Runnable(){
        public void run(){
            if (!ready || preview) return;
            long at=player.getCurrentPosition();
            // Reuse the progress clock after READY. A paused or suppressed
            // player is not stalled, even if the decoder is buffering.
            if (!desired || !foreground ||
                    player.getPlaybackSuppressionReason()!=Player.PLAYBACK_SUPPRESSION_REASON_NONE) {
                stalledSince=0;
            } else {
                long now=SystemClock.elapsedRealtime();
                long position=player.getPlaybackState()==Player.STATE_BUFFERING ? -1 : at;
                if (stalledSince==0 || position!=observedPosition) {
                    observedPosition=position;
                    stalledSince=now;
                } else if (now-stalledSince>=18000) {
                    fail("PLAYBACK_STALLED");
                    return;
                }
            }
            if (player.isPlaying()) {
                if(at-lastTick>=1800){trace("positionMs="+at);lastTick=(int)at;}
                emit("time", Arrays.asList(token,at));
            }
            ui.postDelayed(this,450);
        }
    };
    private void setPlaying(boolean play) {
        desired = play && foreground;
        if (!desired) stalledSince=0;
        if (!ready) return;
        if (desired && !preview && !audioHeld) {
            audioHeld = audio.requestAudioFocus(audioListener,AudioManager.STREAM_MUSIC,AudioManager.AUDIOFOCUS_GAIN)
                == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
            if (!audioHeld) { desired=false; emit("paused",token); }
        }
        ui.removeCallbacks(fallbackTexture);
        if (desired && video!=null && !firstFrame) ui.postDelayed(fallbackTexture,3000);
        if (desired) player.play();
        else {speed(1);player.pause();}
        trace((desired?"play":"pause")+" atMs="+player.getCurrentPosition());
        if (!preview) {
            if (desired) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            session.setPlaybackState(new PlaybackState.Builder().setActions(
                PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE |
                PlaybackState.ACTION_FAST_FORWARD | PlaybackState.ACTION_REWIND | PlaybackState.ACTION_STOP |
                PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS)
                .setState(desired ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                    player.getCurrentPosition(),desired ? 1f : 0f).build());
            session.setActive(foreground);
        }
    }
    private void closeVideo() {
        ui.removeCallbacks(ticker);
        ui.removeCallbacks(fallbackTexture);
        firstFrame=false;
        stalledSince = 0;
        ready = false;
        if (evidence != null) {
            if (player != null) player.removeAnalyticsListener(evidence);
            evidence.finish();
            evidence = null;
        }
        if (player != null) { trace("release"); player.release(); player=null; }
        removeVideo();
        if (surface != null) { surface.release(); surface=null; }
        if (entry != null) { entry.release(); entry=null; }
        if (session != null) session.setActive(false);
        if (audioHeld) { audioHeld=false; audio.abandonAudioFocus(audioListener); }
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    private void suspend(){
        if (player==null) return;
        if (preview) closeVideo();
        else {
            setPlaying(false);
            if (ready) emit("time",Arrays.asList(token,player.getCurrentPosition()));
            emit("paused",token);
        }
    }
    @Override protected void onResume() {
        super.onResume();
        foreground=true;
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY |
            View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION);
        emit("active",true);
    }
    @Override protected void onPause(){
        foreground=false; if(cues!=null)cues.quiet(); suspend(); emit("active",false); super.onPause();
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if (!focused) suspend();
        emit("active",focused && foreground);
    }
    @Override protected void onDestroy() {
        closeVideo();
        if (session != null) session.release();
        if (cues!=null)cues.close();
        if (posters!=null) posters.close();
        session=null; bus=null;
        super.onDestroy();
    }
    @Override public void onBackPressed() { key("back"); }
    private AlertDialog inputDialog;
    private long lastMove;
    private boolean heldRight;
    @Override public boolean dispatchKeyEvent(KeyEvent e) {
        if (inputDialog != null) return super.dispatchKeyEvent(e);
        if (foreground && (player == null || preview) &&
                !e.isCtrlPressed() && !e.isAltPressed() && !e.isMetaPressed()) {
            int code = e.getKeyCode();
            String input = null;
            if (code == KeyEvent.KEYCODE_DEL) input = "erase";
            else if (code >= KeyEvent.KEYCODE_A && code <= KeyEvent.KEYCODE_Z)
                input = "type:" + (char)('a' + code - KeyEvent.KEYCODE_A);
            else if (code >= KeyEvent.KEYCODE_0 && code <= KeyEvent.KEYCODE_9)
                input = "type:" + (char)('0' + code - KeyEvent.KEYCODE_0);
            else if (code >= KeyEvent.KEYCODE_NUMPAD_0 && code <= KeyEvent.KEYCODE_NUMPAD_9)
                input = "type:" + (char)('0' + code - KeyEvent.KEYCODE_NUMPAD_0);
            if (input != null) {
                if (e.getAction() == KeyEvent.ACTION_DOWN) key(input);
                return true;
            }
        }
        if(e.getKeyCode()==KeyEvent.KEYCODE_DPAD_RIGHT){
            if(e.getAction()==KeyEvent.ACTION_UP && heldRight){
                heldRight=false;
                key(e.isCanceled()?"cancelRight":"rightUp");
                return true;
            }
            if(e.getAction()==KeyEvent.ACTION_DOWN && e.getRepeatCount()==0 && ready && !preview && desired){
                heldRight=true;
                key("rightDown");
                return true;
            }
            if(heldRight && e.getRepeatCount()>0)return true;
            if(e.getRepeatCount()==0)heldRight=false;
        }
        String action;
        switch(e.getKeyCode()){
            case KeyEvent.KEYCODE_DPAD_LEFT: action="left"; break;
            case KeyEvent.KEYCODE_DPAD_RIGHT: action="right"; break;
            case KeyEvent.KEYCODE_DPAD_UP: action="up"; break;
            case KeyEvent.KEYCODE_DPAD_DOWN: action="down"; break;
            case KeyEvent.KEYCODE_ENTER: case KeyEvent.KEYCODE_NUMPAD_ENTER:
            case KeyEvent.KEYCODE_BUTTON_A: case KeyEvent.KEYCODE_DPAD_CENTER: action="ok"; break;
            case KeyEvent.KEYCODE_ESCAPE: case KeyEvent.KEYCODE_BACK:
            case KeyEvent.KEYCODE_BUTTON_B: action="back"; break;
            case KeyEvent.KEYCODE_SEARCH: action="search"; break;
            case KeyEvent.KEYCODE_MEDIA_PAUSE: action="pause"; break;
            case KeyEvent.KEYCODE_MEDIA_PLAY: action="play"; break;
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE: action="toggle"; break;
            case KeyEvent.KEYCODE_MEDIA_NEXT: action="next"; break;
            case KeyEvent.KEYCODE_MEDIA_PREVIOUS: action="prev"; break;
            case KeyEvent.KEYCODE_MEDIA_STOP: action="stop"; break;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD: action="ff"; break;
            case KeyEvent.KEYCODE_MEDIA_REWIND: action="rw"; break;
            default: return super.dispatchKeyEvent(e);
        }
        boolean repeatable="left right up down ff rw".contains(action);
        if (e.getAction()==KeyEvent.ACTION_DOWN && (e.getRepeatCount()==0 ||
            (repeatable && e.getEventTime()-lastMove>=105))){
            lastMove=e.getEventTime(); key(action);
        }
        return true;
    }
}
