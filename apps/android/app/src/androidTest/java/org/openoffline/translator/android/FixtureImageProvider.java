package org.openoffline.translator.android;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.provider.OpenableColumns;
import java.io.File;
import java.io.FileNotFoundException;

/** Independent test APK: grants read access only to its fixed synthetic PNG.
 * No AndroidX dependency is available when it runs outside instrumentation. */
public final class FixtureImageProvider extends ContentProvider {
    static final Uri IMAGE = Uri.parse("content://org.openoffline.translator.android.acceptance.test.fixture.images/fixture.png");
    @Override public boolean onCreate() { return true; }
    private boolean valid(Uri uri) {
        return "ranchu".equals(Build.HARDWARE) &&
            "org.openoffline.translator.android.acceptance.test".equals(getContext().getPackageName()) &&
            IMAGE.equals(uri);
    }
    private File image() { return new File(getContext().getCacheDir(), "kat-share-fixture/fixture.png"); }
    @Override public String getType(Uri uri) { return valid(uri) ? "image/png" : null; }
    @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        if (!valid(uri) || !"r".equals(mode)) throw new FileNotFoundException("Not a fixture image");
        return ParcelFileDescriptor.open(image(), ParcelFileDescriptor.MODE_READ_ONLY);
    }
    @Override public Cursor query(Uri uri, String[] projection, String selection, String[] args, String sort) {
        if (!valid(uri)) return null;
        final MatrixCursor result = new MatrixCursor(new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE});
        result.addRow(new Object[]{"fixture.png", image().length()});
        return result;
    }
    @Override public Uri insert(Uri uri, ContentValues values) { throw new UnsupportedOperationException(); }
    @Override public int delete(Uri uri, String selection, String[] args) { throw new UnsupportedOperationException(); }
    @Override public int update(Uri uri, ContentValues values, String selection, String[] args) { throw new UnsupportedOperationException(); }
}
