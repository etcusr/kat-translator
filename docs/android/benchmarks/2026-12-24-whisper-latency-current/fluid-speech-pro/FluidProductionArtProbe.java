package org.openoffline.translator.inference;
import java.nio.file.*;
import java.util.concurrent.*;
/** Run only on a disposable emulator with exact installed package and the previously licensed PCM corpus. */
public class FluidProductionArtProbe {
 public static void main(String[] args)throws Exception {
  String model=args[0],root=args[1];
  try(OfflineMedia media=new OfflineMedia()){
   long start=System.nanoTime();media.preloadFluidSpeechPro(model,"en",()->false);
   System.out.println("COLD "+FluidArtProbe.time(start));
   for(String[] item:Files.readAllLines(Paths.get(root,"plan.tsv")).stream().map(s->s.split("\t")).toArray(String[][]::new)){
    float[] input=FluidArtProbe.pcm(root+"/"+item[0]+".pcm");start=System.nanoTime();
    try{
     Transcript result=media.transcribeFluidSpeechPro(model,input,item[1],()->false);
     FluidArtProbe.require(result.getLanguage().equals(item[1]),"explicit language");
     FluidArtProbe.require("fluid-speech-pro-accuracy4".equals(result.getRecognitionRuntime()),"actual runtime");
     System.out.println("RESULT\t"+item[0]+"\t"+item[1]+"\t"+FluidArtProbe.time(start)+"\t"+result.getText().replace('\n',' '));
    } catch(IllegalStateException e){System.out.println("ERROR\t"+item[0]+"\t"+item[1]+"\t"+e.getMessage());}
   }
   for(String language:new String[]{"auto","vi"}) {
    try{media.transcribeFluidSpeechPro(model,new float[16000],language,()->false);throw new AssertionError("unsupported route");}
    catch(IllegalArgumentException expected){System.out.println("REJECT "+language);}
   }
   try{media.transcribeFluidSpeechPro(model,new float[480001],"ru",()->false);throw new AssertionError("long route");}
   catch(IllegalArgumentException expected){System.out.println("REJECT long");}
   try{media.transcribeFluidSpeechPro(model,new float[16000],"ru",()->false);throw new AssertionError("silence");}
   catch(IllegalStateException expected){System.out.println("SILENCE "+expected.getMessage());}
   ScheduledExecutorService timer=Executors.newSingleThreadScheduledExecutor();
   try{
    timer.schedule(()->media.cancel(),100,TimeUnit.MILLISECONDS);start=System.nanoTime();
    try{media.transcribeFluidSpeechPro(model,FluidArtProbe.pcm(root+"/pk-ru-fleurs-000.pcm"),"ru",()->false);throw new AssertionError("cancel");}
    catch(CancellationException expected){System.out.println("CANCEL "+FluidArtProbe.time(start));}
   }finally{timer.shutdownNow();}
   Transcript reuse=media.transcribeFluidSpeechPro(model,FluidArtProbe.pcm(root+"/semantic-en.pcm"),"en",()->false);
   FluidArtProbe.require(reuse.getText().toLowerCase().contains("cancel"),"reuse text");
   FluidArtProbe.require(media.getRecognitionLoads()==1,"warm owner reuse");
   System.out.println("REUSE "+reuse.getText());media.releaseRecognition();
   FluidArtProbe.require(media.getRecognitionRuntime()==null,"release runtime");
  }
  System.out.println("PRODUCTION_ART_OK");
 }
}
