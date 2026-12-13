package dev.surfacephp.plugins.scanner;

import android.Manifest;
import android.app.Activity;
import android.app.Dialog;
import android.content.pm.PackageManager;
import android.hardware.Camera;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;
import dev.surfacephp.app.SurfacePlugin;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.function.Consumer;
import org.json.JSONObject;

/** A user-initiated, on-device QR scanner. Camera frames never leave the phone. */
@SuppressWarnings("deprecation")
public final class QrScanner implements SurfacePlugin {
    private boolean includeBarcodes;
    private static final int CAMERA_PERMISSION = 41051;
    private Activity activity;
    private Consumer<JSONObject> pending;
    private Dialog dialog;
    private Camera camera;
    private ExecutorService decoder;

    @Override
    public void call(Activity activity, String operation, JSONObject payload, Consumer<JSONObject> complete) {
        if (!"scan".equals(operation)) {
            complete.accept(result(false, "Unknown QR operation"));
            return;
        }
        if (pending != null) {
            complete.accept(result(false, "A QR scan is already open"));
            return;
        }
        if (payload.has("includeBarcodes") && !(payload.opt("includeBarcodes") instanceof Boolean)) {
            complete.accept(result(false, "includeBarcodes must be a boolean"));
            return;
        }
        includeBarcodes = payload.optBoolean("includeBarcodes", false);
        this.activity = activity;
        pending = complete;
        try {
            if (activity.checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
                activity.requestPermissions(new String[]{Manifest.permission.CAMERA}, CAMERA_PERMISSION);
            } else {
                open();
            }
        } catch (RuntimeException error) {
            finish(false, "Unable to start scanner");
        }
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] results) {
        if (requestCode != CAMERA_PERMISSION || pending == null) return;
        if (results.length > 0 && results[0] == PackageManager.PERMISSION_GRANTED) open();
        else finish(false, "Camera permission was denied");
    }

    private void open() {
        decoder = Executors.newSingleThreadExecutor();
        dialog = new Dialog(activity);
        Dialog current = dialog;
        dialog.setTitle("Scan code");
        LinearLayout layout = new LinearLayout(activity);
        layout.setOrientation(LinearLayout.VERTICAL);
        TextView label = new TextView(activity);
        label.setText(includeBarcodes ? "Scan a QR code or barcode" : "Scan a QR code");
        label.setPadding(24, 24, 24, 24);
        layout.addView(label);
        SurfaceView preview = new SurfaceView(activity);
        layout.addView(preview, new LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, 0, 1));
        Button cancel = new Button(activity);
        cancel.setText("Cancel");
        cancel.setOnClickListener(view -> finish(true, null));
        layout.addView(cancel);
        preview.getHolder().addCallback(new SurfaceHolder.Callback() {
            @Override public void surfaceCreated(SurfaceHolder holder) {
                if (dialog != current) return;
                try {
                    camera = Camera.open();
                    Camera.Parameters parameters = camera.getParameters();
                    Camera.Size selected = parameters.getPreviewSize();
                    for (Camera.Size size : parameters.getSupportedPreviewSizes()) {
                        if (size.width == 640 && size.height == 480) {
                            selected = size;
                            break;
                        }
                    }
                    parameters.setPreviewSize(selected.width, selected.height);
                    if (parameters.getSupportedFocusModes().contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE)) {
                        parameters.setFocusMode(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE);
                    }
                    camera.setParameters(parameters);
                    Camera.CameraInfo info = new Camera.CameraInfo();
                    Camera.getCameraInfo(0, info);
                    int rotation = activity.getWindowManager().getDefaultDisplay().getRotation() * 90;
                    camera.setDisplayOrientation((info.orientation - rotation + 360) % 360);
                    camera.setPreviewDisplay(holder);
                    camera.startPreview();
                    nextFrame();
                } catch (Exception error) {
                    finish(false, "Camera is unavailable");
                }
            }
            @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {}
            @Override public void surfaceDestroyed(SurfaceHolder holder) {
                if (dialog == current) releaseCamera();
            }
        });
        dialog.setContentView(layout);
        dialog.setOnDismissListener(value -> {
            if (dialog == current) finish(true, null);
        });
        dialog.show();
        dialog.getWindow().setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    private void nextFrame() {
        if (camera == null || pending == null || decoder == null) return;
        camera.setOneShotPreviewCallback((data, source) -> {
            if (pending == null || decoder == null || source != camera) return;
            Consumer<JSONObject> session = pending;
            Activity host = activity;
            boolean allFormats = includeBarcodes;
            Camera.Size size = source.getParameters().getPreviewSize();
            byte[] frame = data.clone();
            decoder.execute(() -> {
                String decoded = Decoder.read(frame, size.width, size.height, allFormats);
                host.runOnUiThread(() -> {
                    if (pending != session || source != camera) return;
                    if (decoded != null) finish(true, decoded);
                    else nextFrame();
                });
            });
        });
    }

    private void releaseCamera() {
        if (camera != null) {
            Camera current = camera;
            camera = null;
            try {
                current.setPreviewCallback(null);
                current.stopPreview();
            } catch (RuntimeException ignored) {
            } finally {
                current.release();
            }
        }
    }

    @Override
    public void onHostStopped() {
        finish(true, null);
    }

    private void finish(boolean ok, String value) {
        Consumer<JSONObject> complete = pending;
        if (complete == null) return;
        pending = null;
        activity = null;
        releaseCamera();
        if (decoder != null) {
            decoder.shutdownNow();
            decoder = null;
        }
        if (dialog != null) {
            Dialog current = dialog;
            dialog = null;
            current.dismiss();
        }
        complete.accept(result(ok, value));
    }

    private static JSONObject result(boolean ok, String value) {
        JSONObject object = new JSONObject();
        try {
            object.put("ok", ok);
            object.put(ok ? "value" : "error", value == null ? JSONObject.NULL : value);
        } catch (Exception impossible) { throw new IllegalStateException(impossible); }
        return object;
    }
}
