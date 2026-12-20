package tv.robox.app;
import android.content.Context;
import android.media.AudioAttributes;
import android.media.SoundPool;
import android.os.SystemClock;
import android.provider.Settings;
import java.util.HashMap;
import java.util.HashSet;
import java.util.function.BooleanSupplier;

final class UiCues {
    private final Context context;
    private final BooleanSupplier active;
    private final SoundPool pool;
    private final HashMap<String,Integer> ids=new HashMap<>();
    private final HashSet<Integer> ready=new HashSet<>();
    private long lastMove, pendingWelcome;
    private int stream, previous, streak;
    private boolean closed;

    UiCues(Context context, BooleanSupplier active){
        this.context=context;
        this.active=active;
        pool=new SoundPool.Builder().setMaxStreams(2).setAudioAttributes(new AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build();
        pool.setOnLoadCompleteListener((p,i,status)->{
            if(closed||status!=0)return;
            ready.add(i);
            if(pendingWelcome>SystemClock.uptimeMillis()&&Integer.valueOf(i).equals(ids.get("welcome"))) play("welcome");
        });
        ids.put("welcome",pool.load(context,R.raw.rb_welcome,1));
        ids.put("move",pool.load(context,R.raw.rb_move,1));
        ids.put("tabRight",pool.load(context,R.raw.rb_tab,1));
        ids.put("tabLeft",pool.load(context,R.raw.rb_tab_left,1));
        ids.put("slideRight",pool.load(context,R.raw.rb_slide_right,1));
        ids.put("slideLeft",pool.load(context,R.raw.rb_slide_left,1));
        ids.put("select",pool.load(context,R.raw.rb_select,1));
        ids.put("back",pool.load(context,R.raw.rb_back,1));
    }
    void play(String key){
        if(closed||!active.getAsBoolean())return;
        Integer sample=ids.get(key);
        if(sample==null)return;
        long now=SystemClock.uptimeMillis();
        pendingWelcome=0;
        if(!ready.contains(sample)){
            if("welcome".equals(key))pendingWelcome=now+550;
            return;
        }
        if(Settings.System.getInt(context.getContentResolver(),Settings.System.SOUND_EFFECTS_ENABLED,1)==0)return;
        boolean horizontal=key.startsWith("slide") || key.startsWith("tab");
        float volume=.63f;
        if(horizontal || "move".equals(key)){
            long interval=now-lastMove;
            if(interval<(horizontal?90:125))return;
            streak=horizontal && interval<205 ? Math.min(streak+1,2) : 0;
            if(streak>0)volume=streak==1?.44f:.32f;
            lastMove=now;
        }
        // A second stream lets a short glide fade out without an audible cut.
        if(previous!=0)pool.stop(previous);
        previous=stream;
        stream=pool.play(sample,volume,volume,1,0,1f);
        if(android.util.Log.isLoggable("roboxEvidence",android.util.Log.DEBUG))
            android.util.Log.d("roboxEvidence","cue="+key+" started="+(stream!=0));
    }
    void quiet(){
        pendingWelcome=lastMove=0;
        if(!closed) {
            if(previous!=0)pool.stop(previous);
            if(stream!=0)pool.stop(stream);
        }
        previous=stream=streak=0;
    }
    void close(){ closed=true;pool.release(); }
}
