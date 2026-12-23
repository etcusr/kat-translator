package org.openoffline.translator.android;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.widget.Button;
import java.io.File;
import java.io.FileOutputStream;

/** Test APK only, a separate app sharing its own synthetic screenshot. */
public final class ImageShareSender extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        if (!"ranchu".equals(Build.HARDWARE) ||
            !"org.openoffline.translator.android.acceptance.test".equals(getPackageName())) {
            finish(); return;
        }
        android.widget.LinearLayout column=new android.widget.LinearLayout(this);
        column.setOrientation(android.widget.LinearLayout.VERTICAL);
        addButton(column,"Share synthetic screenshot",false);
        addButton(column,"Share second synthetic screenshot",true);
        setContentView(column);
    }

    private void addButton(android.widget.LinearLayout column,String title,boolean second) {
        Button button = new Button(this);
        button.setText(title);
        button.setAllCaps(false);
        button.setOnClickListener(v -> {
            try {
                File folder = new File(getCacheDir(),"kat-share-fixture");
                if (!folder.mkdirs() && !folder.isDirectory()) throw new IllegalStateException();
                File file = new File(folder,"fixture.png");
                Bitmap bitmap = Bitmap.createBitmap(second?900:1100,480,Bitmap.Config.ARGB_8888);
                Canvas canvas = new Canvas(bitmap);
                canvas.drawColor(Color.WHITE);
                Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
                paint.setColor(Color.BLACK);paint.setTextSize(54);
                canvas.drawText(second?"The bus leaves at seven.":"The train leaves at nine.",40,150,paint);
                canvas.drawText(second?"Tickets cost 34 dollars.":"Tickets cost 12 dollars.",40,265,paint);
                try (FileOutputStream stream = new FileOutputStream(file)) {
                    if(!bitmap.compress(Bitmap.CompressFormat.PNG,100,stream))throw new IllegalStateException();
                } finally { bitmap.recycle(); }
                Uri uri=FixtureImageProvider.IMAGE;
                Intent intent=new Intent(Intent.ACTION_SEND).setType("image/png")
                    .putExtra(Intent.EXTRA_STREAM,uri)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .setPackage("org.openoffline.translator.android.acceptance");
                intent.setClipData(ClipData.newRawUri("synthetic screenshot",uri));
                startActivity(intent);
            } catch (Exception e) { button.setText("Fixture share failed"); }
        });
        column.addView(button);
    }
}
