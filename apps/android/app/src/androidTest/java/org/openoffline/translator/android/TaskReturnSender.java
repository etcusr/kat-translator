package org.openoffline.translator.android;

import android.app.Activity;
import android.content.Intent;
import android.os.Build;
import android.os.Bundle;
import android.widget.Button;

/** A separate test APK sends only its fixed sample, never launch extras or clipboard data. */
public final class TaskReturnSender extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        if (!"ranchu".equals(Build.HARDWARE) ||
                !"org.openoffline.translator.android.acceptance.test".equals(getPackageName())) {
            finish();
            return;
        }
        Button button = new Button(this);
        button.setText("Share sample");
        button.setAllCaps(false);
        button.setOnClickListener(view -> startActivity(new Intent(Intent.ACTION_SEND)
                .setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, "Coffee costs five dollars.")
                .setPackage("org.openoffline.translator.android.acceptance")));
        setContentView(button);
    }
}
