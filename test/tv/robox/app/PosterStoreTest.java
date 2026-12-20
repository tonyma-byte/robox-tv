package tv.robox.app;
import java.io.*;
import java.nio.file.Files;
import java.util.Arrays;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;
public final class PosterStoreTest {
    private static void check(boolean ok){ if(!ok)throw new AssertionError(); }
    public static void main(String[] args)throws Exception{
        check(PosterStore.budget(1_000_000_000L)==20_000_000L);
        check(PosterStore.budget(Long.MAX_VALUE)==80L*1024*1024);
        check(PosterStore.budget(0)==0);
        burst(new File(args[0]));
        File dir=Files.createTempDirectory(new File(args[0]).toPath(),"lru-").toFile();
        String a=PosterStore.key("a","agent","ref"), b=PosterStore.key("b","",""), c=PosterStore.key("c","","");
        check(!a.equals(PosterStore.key("a","agent","")));
        check(!a.equals(PosterStore.key("a","","ref")));
        PosterStore disk=new PosterStore(dir,16);
        byte[] img=new byte[]{1,2,3,4,5,6,7,8};
        disk.put(a,img);disk.put(b,img);
        check(Arrays.equals(disk.read(a),img));
        disk.put(c,img);check(disk.read(b)==null);
        check(Arrays.equals(disk.read(a),img)&&Arrays.equals(disk.read(c),img));
        disk.put(b,new byte[17]);check(disk.read(b)==null && disk.read(a)!=null);
        disk.close();
        new File(dir,a).setLastModified(System.currentTimeMillis()-5000);
        PosterStore reduced=new PosterStore(dir,8);
        check(reduced.read(a)==null && Arrays.equals(reduced.read(c),img));
        reduced.close();
        PosterStore none=new PosterStore(dir,0);
        check(none.read(c)==null);none.put(b,img);check(none.read(b)==null);
        none.close();
        Files.delete(dir.toPath());
        System.out.println("PASS: budget, max, header isolation, LRU, oversize, restart, reduced budget, zero storage");
    }
    private static void burst(File root)throws Exception{
        File dir=Files.createTempDirectory(root.toPath(),"posters-").toFile();
        PosterStore disk=new PosterStore(dir,1024);
        CountDownLatch replies=new CountDownLatch(50);
        AtomicInteger visible=new AtomicInteger(), cancelled=new AtomicInteger();
        try {
            synchronized(disk){
                for(int i=0;i<49;i++){
                    String url="https://example.invalid/"+i;
                    disk.put(PosterStore.key(url,"",""),new byte[]{(byte)i});
                    int index=i;
                    disk.fetch(i,url,"","",false,false,bytes->{
                        if(index>=36 && index<48 && bytes!=null && bytes.length==1 && bytes[0]==index)visible.incrementAndGet();
                        if(index==48 && bytes==null)cancelled.incrementAndGet();
                        replies.countDown();
                    });
                }
                disk.fetch(49,"https://example.invalid/prefetch","","",false,true,b->replies.countDown());
                disk.cancel(48);
                check(cancelled.get()==1);
            }
            check(replies.await(5,TimeUnit.SECONDS));
            check(visible.get()==12 && cancelled.get()==1);
            System.out.println("PASS: newest 12 posters, prefetch priority, offscreen cancellation");
        } finally {
            disk.close();
            new PosterStore(dir,0).read("clear");
            Files.delete(dir.toPath());
        }
    }
}
