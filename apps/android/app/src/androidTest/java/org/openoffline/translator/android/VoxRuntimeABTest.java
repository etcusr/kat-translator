package org.openoffline.translator.android;
import android.content.Context;
import android.os.Build;
import android.os.Bundle;
import android.os.Debug;
import android.os.SystemClock;
import android.util.Base64;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.openoffline.translator.android.packages.PackageDownloads;
import org.openoffline.translator.android.packages.PackageRepository;
import org.openoffline.translator.inference.VoxEngine;
import java.io.File;
import java.nio.charset.StandardCharsets;
import static org.junit.Assert.*;
import static org.junit.Assume.assumeTrue;

@RunWith(AndroidJUnit4.class)
public class VoxRuntimeABTest {
    private void report(String s) {
        Bundle b=new Bundle();b.putString("stream","\n"+s+"\n");
        InstrumentationRegistry.getInstrumentation().sendStatus(0,b);
    }
    private static double ms(long start){return (SystemClock.elapsedRealtimeNanos()-start)/1000000.0;}
    @Test public void exactOutputsAndDiagnosticTiming() throws Exception {
        Context c=InstrumentationRegistry.getInstrumentation().getTargetContext();
        assumeTrue(c.getPackageName().endsWith(".acceptance") && "ranchu".equals(Build.HARDWARE) &&
            "1".equals(InstrumentationRegistry.getArguments().getString("syntheticVoxAB")));
        PackageRepository repo=PackageDownloads.INSTANCE.repository(c);
        long deadline=SystemClock.elapsedRealtime()+90000;
        while(!repo.getRestored().getValue() && SystemClock.elapsedRealtime()<deadline) Thread.sleep(100);
        assertTrue(repo.getRestored().getValue());
        File model=repo.installedPath("voxnexus-mt-0.6b-q4-0");
        assertNotNull(model);
        String[][] cases={
            {"en","ru","The library opens at nine. Please do not change the original reservation."},
            {"ru","en","Том прибыл в пять часов. На складе тысяча сорок восемь заявок."},
            {"zh","ru","明天早上我们将在火车站见面，请保留原来的预订。酒店靠近城市中心，早餐包括在房费内。请不要更改地址。如果有变化，请提前联系前台。"},
            {"en","zh","We will meet at the station at half past four in the afternoon and take the train at five. Do not lose the tickets."},
            {"ru","vi","Моя гостиница находится рядом с рынком. Сколько стоит поездка в аэропорт?"},
            {"vi","ru","Xin chào, tôi muốn mua hai vé đến ga trung tâm vào sáng mai."},
            {"en","ru","The village has a small train station near the garden. We want to visit the museum in the morning and return to the hotel after lunch. The restaurant beside the station serves local food and fresh tea. Please keep the original reservation and do not change the destination without asking us."},
            {"ru","en","Туристы приехали в небольшой город и решили остановиться рядом с вокзалом. Утром они посетят музей, а вечером вернутся в гостиницу. Пожалуйста, не меняйте адрес и не отменяйте бронирование без нашего согласия."},
            {"th","ru","กรุณาเก็บการจองเดิมไว้ และแจ้งให้ทราบล่วงหน้าหากมีการเปลี่ยนแปลง"},
            {"ru","th","Мы встретимся возле вокзала завтра утром. Хотим заказать два билета."},
            {"en","es","The receipt lists an amount of 2345.678 euros and a date of December 22. Please preserve both amounts."},
            {"es","ru","La biblioteca está abierta todos los días excepto los domingos. La entrada cuesta doce euros."}
        };
        long t=SystemClock.elapsedRealtimeNanos();
        long pssBefore=Debug.getPss();
        try(VoxEngine vox=new VoxEngine(model.getPath())){
            report("VOX_AB_LOAD ms="+ms(t)+" pss_before_kib="+pssBefore+" pss_after_kib="+Debug.getPss());
            assertNotNull(vox.translate("The meeting will start at nine tomorrow morning.","en","ru"));
            for(int rep=0;rep<3;rep++) for(int i=0;i<cases.length;i++){
                String[] x=cases[(i+rep*5)%cases.length];
                int id=(i+rep*5)%cases.length;
                long start=SystemClock.elapsedRealtimeNanos();
                VoxEngine.Result result=vox.translate(x[2],x[0],x[1]);
                double elapsed=ms(start);assertNotNull(result);assertFalse(result.getText().isEmpty());
                String output=Base64.encodeToString(result.getText().getBytes(StandardCharsets.UTF_8), Base64.NO_WRAP);
                report("VOX_AB_OUT id="+id+" rep="+rep+" pair="+x[0]+"-"+x[1]+" ms="+elapsed+" first_ms="+result.getFirstSeconds()*1000.0+" pss_kib="+Debug.getPss()+" text="+output);
            }
        }
        report("VOX_AB_PASS");
    }
}
