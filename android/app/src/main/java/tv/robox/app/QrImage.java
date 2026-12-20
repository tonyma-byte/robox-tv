package tv.robox.app;

import android.graphics.Bitmap;
import android.graphics.Color;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.EncodeHintType;
import com.google.zxing.WriterException;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;
import java.io.ByteArrayOutputStream;
import java.util.Collections;

public final class QrImage {
    private QrImage() {}

    public static Bitmap render(String value, int size) throws WriterException {
        BitMatrix pixels = new QRCodeWriter().encode(value, BarcodeFormat.QR_CODE, size, size,
                Collections.singletonMap(EncodeHintType.CHARACTER_SET, "UTF-8"));
        int w = pixels.getWidth(), h = pixels.getHeight();
        int[] colors = new int[w*h];
        for (int y=0; y<h; y++) for (int x=0; x<w; x++)
            colors[y*w+x] = pixels.get(x,y) ? Color.BLACK : Color.WHITE;
        return Bitmap.createBitmap(colors, w, h, Bitmap.Config.ARGB_8888);
    }

    static byte[] png(String value) throws WriterException {
        Bitmap bitmap = render(value, 0);
        try {
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, bytes);
            return bytes.toByteArray();
        } finally {
            bitmap.recycle();
        }
    }
}
