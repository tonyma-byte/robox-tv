package tv.robox.app;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/** Private poster files. All I/O, including first directory scan, is off the UI thread. */
final class PosterStore {
    static final long MAX_BYTES=80L*1024*1024;
    private static final int SINGLE_LIMIT=8*1024*1024;
    static long budget(long usable){return Math.min(MAX_BYTES,Math.max(0L,usable/50));}
    private final File dir;
    private final long limit;
    private long used;
    private final LinkedHashMap<String,Long> sizes=new LinkedHashMap<>(128,0.75f,true);
    private boolean scanned;
    interface Reply { void done(byte[] bytes); }
    // Empty bytes signal a transient failure. Null is a terminal miss or cancellation.
    private static final byte[] RETRY=new byte[0];
    private final LinkedBlockingDeque<Runnable> queue=new LinkedBlockingDeque<Runnable>(32){
        @Override public boolean offer(Runnable r){
            return ((Request)r).prefetch ? offerLast(r) : offerFirst(r);
        }
    };
    private final ThreadPoolExecutor pool=new ThreadPoolExecutor(2,2,10,TimeUnit.SECONDS,
            queue,new ThreadPoolExecutor.AbortPolicy());
    private final class Request implements Runnable {
        final int id;
        final String url,ua,ref;
        final boolean upgrade,prefetch;
        final Reply reply;
        volatile boolean cancelled;
        volatile HttpURLConnection connection;
        Request(int id,String url,String ua,String ref,boolean upgrade,boolean prefetch,Reply reply){
            this.id=id;this.url=url;this.ua=ua;this.ref=ref;
            this.upgrade=upgrade;this.prefetch=prefetch;this.reply=reply;
        }
        @Override public void run(){
            byte[] result=null;
            try{if(!cancelled)result=load(url,ua,ref,this);}
            catch(IOException e){result=RETRY;}
            catch(Exception ignored){}
            finish(result);
        }
        void finish(byte[] data){
            if(pending.remove(this))reply.done(cancelled?null:data);
        }
        void cancel(){
            cancelled=true;
            if(pool.remove(this)){finish(null);return;}
            HttpURLConnection c=connection;
            if(c!=null)CompletableFuture.runAsync(c::disconnect);
        }
    }
    private final Set<Request> pending=ConcurrentHashMap.newKeySet();
    final AtomicInteger hits=new AtomicInteger();
    PosterStore(File path,long limit) {this.dir=path;this.limit=limit;}
    PosterStore(File root){this(new File(root,"tv-posters-v1"),budget(root.getUsableSpace()));}
    long capacity(){return limit;}
    void cancel(boolean all){
        for(Request r:pending)if(all||r.upgrade)r.cancel();
    }
    void cancel(int id){for(Request r:pending)if(r.id==id)r.cancel();}
    void close(){cancel(true);pool.shutdown();}
    void fetch(String url,String ua,String ref,boolean upgrade,Reply reply){
        fetch(0,url,ua,ref,upgrade,false,reply);
    }
    void fetch(int id,String url,String ua,String ref,boolean upgrade,boolean prefetch,Reply reply){
        Request r=new Request(id,url,ua,ref,upgrade,prefetch,reply);
        pending.add(r);
        // Submissions come from the platform thread. Never evict a card for a prefetch.
        if(!prefetch && queue.remainingCapacity()==0){
            Request oldest=(Request)queue.pollLast();
            if(oldest!=null)oldest.finish(RETRY);
        }
        try{pool.execute(r);}
        catch(RejectedExecutionException e){r.finish(pool.isShutdown()?null:RETRY);}
    }
    static String key(String url,String ua,String ref)throws Exception{
        byte[] hash=MessageDigest.getInstance("SHA-256").digest((url+"\n"+ua+"\n"+ref).getBytes(StandardCharsets.UTF_8));
        StringBuilder b=new StringBuilder(64);
        for(byte x:hash)b.append(Integer.toHexString(256+(x&255)).substring(1));
        return b.toString();
    }
    private void scan() {
        if(scanned)return;
        if(!dir.isDirectory()&&!dir.mkdirs())return;
        File[] files=dir.listFiles(); if(files==null)return;
        Arrays.sort(files,Comparator.comparingLong(File::lastModified));
        for(File f:files){
            if(!f.isFile())continue;
            String name=f.getName();
            if(name.matches("[0-9a-f]{64}\\.part")){ f.delete();continue; }
            if(!name.matches("[0-9a-f]{64}"))continue;
            long length=f.length();
            sizes.put(name,length);used+=length;
        }
        scanned=true;
        reserve(0);
    }
    private boolean reserve(long needed){
        Iterator<Map.Entry<String,Long>> it=sizes.entrySet().iterator();
        while(used+needed>limit && it.hasNext()){
            Map.Entry<String,Long> eldest=it.next();
            File f=new File(dir,eldest.getKey());
            if(!f.exists()||f.delete()){used-=eldest.getValue();it.remove();}
        }
        return used+needed<=limit;
    }
    synchronized byte[] read(String id){
        scan();
        Long size=sizes.get(id); if(size==null)return null;
        File f=new File(dir,id);
        if(size>0&&size<=SINGLE_LIMIT&&f.length()==size){
            try(DataInputStream in=new DataInputStream(new FileInputStream(f))){
                byte[] data=new byte[size.intValue()];
                in.readFully(data);f.setLastModified(System.currentTimeMillis());
                hits.incrementAndGet();
                return data;
            }catch(IOException ignored){}
        }
        if(!f.exists()||f.delete()){sizes.remove(id);used-=size;}
        return null;
    }
    synchronized void put(String id,byte[] bytes){
        scan();
        if(!scanned||bytes.length==0||bytes.length>Math.min(limit,SINGLE_LIMIT)||sizes.containsKey(id)||!reserve(bytes.length))return;
        File temp=new File(dir,id+".part");
        try{
            try(FileOutputStream out=new FileOutputStream(temp)){out.write(bytes);}
            if(!temp.renameTo(new File(dir,id)))return;
            sizes.put(id,(long)bytes.length); used+=bytes.length;
        }catch(IOException ignored){}finally{if(temp.exists())temp.delete();}
    }
    private byte[] load(String url,String ua,String ref,Request r)throws Exception {
        String id=key(url,ua,ref);
        byte[] hit=read(id);
        if(hit!=null || r.cancelled)return hit;
        HttpURLConnection conn=(HttpURLConnection)new URL(url).openConnection();
        conn.setUseCaches(false);
        conn.setConnectTimeout(6500);conn.setReadTimeout(9000);
        if(!ua.isEmpty())conn.setRequestProperty("User-Agent",ua);
        if(!ref.isEmpty())conn.setRequestProperty("Referer",ref);
        try{
            r.connection=conn;
            if(r.cancelled)return null;
            int status=conn.getResponseCode();
            if(status==408||status>=500)return RETRY;
            if(status!=200||conn.getContentLength()>SINGLE_LIMIT)return null;
            ByteArrayOutputStream out=new ByteArrayOutputStream(32768);
            try(InputStream in=conn.getInputStream()){
                int n;byte[] block=new byte[16384];
                while((n=in.read(block))!=-1){
                    if(r.cancelled || out.size()+n>SINGLE_LIMIT)return null;
                    out.write(block,0,n);
                }
            }
            if(r.cancelled)return null;
            byte[] bytes=out.toByteArray();
            String control=String.valueOf(conn.getHeaderField("Cache-Control")).toLowerCase(Locale.ROOT);
            if(!control.contains("no-store")&&!control.contains("no-cache")&&!control.contains("max-age=0")
               && bytes.length>12 && ((bytes[0]&255)==255||(bytes[0]&255)==137||bytes[0]=='G'||bytes[0]=='R'||bytes[4]=='f'))put(id,bytes);
            return bytes;
        }finally{r.connection=null;conn.disconnect();}
    }
}
