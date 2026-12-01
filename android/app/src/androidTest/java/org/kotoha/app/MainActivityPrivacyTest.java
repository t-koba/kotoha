package org.kotoha.app;

import android.app.UiAutomation;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.os.Build;
import android.test.ActivityInstrumentationTestCase2;
import android.util.Log;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewGroupOverlay;
import android.view.WindowManager;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/**
 * Emulator callback/flag and in-memory screenshot coverage using synthetic content.
 * This does not test app-switcher thumbnails or physical-device behavior.
 */
@SuppressWarnings("deprecation") // Android SDK test APIs; no third-party test dependencies.
public final class MainActivityPrivacyTest extends ActivityInstrumentationTestCase2<MainActivity> {
    public MainActivityPrivacyTest() {
        super(MainActivity.class);
    }

    public void testSecureFlagTracksPauseResume() throws Throwable {
        MainActivity activity = getActivity();
        runTestOnUiThread(() -> {
            assertFalse("Foreground capture starts enabled", isSecure(activity));
            // Reuse the activity so each resume must also reset the captured flag state.
            for (boolean initiallySecure : new boolean[] {false, true, false}) {
                if (initiallySecure) {
                    activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
                } else {
                    activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
                }
                getInstrumentation().callActivityOnPause(activity);
                try {
                    assertTrue("Pause must secure the window", isSecure(activity));
                } finally {
                    getInstrumentation().callActivityOnResume(activity);
                }
                assertEquals("Resume must preserve the prior secure state",
                        initiallySecure, isSecure(activity));
            }
        });
    }

    public void testSecureFlagSuppressesScreenshotUntilResume() throws Throwable {
        assertTrue("Window screenshot probe requires Android 15 or newer",
                Build.VERSION.SDK_INT >= 35);
        MainActivity activity = getActivity();
        UiAutomation automation = getInstrumentation().getUiAutomation();
        assertNotNull("Screenshot automation must be available", automation);

        View decor = activity.getWindow().getDecorView();
        ViewGroupOverlay overlay = ((ViewGroup) decor).getOverlay();
        ColorDrawable marker = new ColorDrawable(Color.MAGENTA);
        int size = Math.round(48 * activity.getResources().getDisplayMetrics().density);
        int[] localCenter = {-1, -1};
        int[] screenCenter = {-1, -1};
        int[] decorGeometry = {-1, -1, -1, -1};
        boolean[] paused = {false};
        boolean[] markerAdded = {false};
        try {
            runTestOnUiThread(() -> {
                assertFalse("Foreground capture starts enabled", isSecure(activity));
                assertTrue("Activity decor must be laid out",
                        decor.getWidth() > 0 && decor.getHeight() > 0);
                int left = (decor.getWidth() - size) / 2;
                int top = (decor.getHeight() - size) / 2;
                int[] decorLocation = new int[2];
                decor.getLocationOnScreen(decorLocation);
                marker.setBounds(left, top, left + size, top + size);
                // Draw in the window's topmost view overlay, above Flutter's rendering surface.
                overlay.add(marker);
                markerAdded[0] = true;
                decor.invalidate();
                localCenter[0] = left + size / 2;
                localCenter[1] = top + size / 2;
                screenCenter[0] = decorLocation[0] + localCenter[0];
                screenCenter[1] = decorLocation[1] + localCenter[1];
                decorGeometry[0] = decor.getWidth();
                decorGeometry[1] = decor.getHeight();
                decorGeometry[2] = decorLocation[0];
                decorGeometry[3] = decorLocation[1];
            });
            awaitFrameCommit(decor);
            assertMarkerScreenshot(automation, activity, localCenter, screenCenter,
                    decorGeometry, true);

            runTestOnUiThread(() -> {
                paused[0] = true;
                getInstrumentation().callActivityOnPause(activity);
                assertTrue("Pause must secure the window", isSecure(activity));
            });
            awaitFrameCommit(decor);
            // Direct callback invocation leaves the app on screen; this is not recents UI.
            assertMarkerScreenshot(automation, activity, localCenter, screenCenter,
                    decorGeometry, false);

            runTestOnUiThread(() -> {
                getInstrumentation().callActivityOnResume(activity);
                paused[0] = false;
                assertFalse("Resume must restore foreground capture", isSecure(activity));
            });
            awaitFrameCommit(decor);
            assertMarkerScreenshot(automation, activity, localCenter, screenCenter,
                    decorGeometry, true);
        } finally {
            runTestOnUiThread(() -> {
                try {
                    if (paused[0]) getInstrumentation().callActivityOnResume(activity);
                } finally {
                    if (markerAdded[0]) {
                        overlay.remove(marker);
                        decor.invalidate();
                    }
                }
            });
        }
    }

    private void awaitFrameCommit(View decor) throws Throwable {
        CountDownLatch committed = new CountDownLatch(1);
        runTestOnUiThread(() -> {
            decor.getViewTreeObserver().registerFrameCommitCallback(committed::countDown);
            decor.invalidate();
        });
        assertTrue("Window frame must be submitted before screenshot capture",
                committed.await(10, TimeUnit.SECONDS));
    }

    private void assertMarkerScreenshot(UiAutomation automation, MainActivity activity,
            int[] localCenter, int[] screenCenter, int[] decorGeometry,
            boolean expectVisible) {
        // Android 15 synchronously flushes SurfaceFlinger before capturing this window surface.
        Bitmap screenshot = automation.takeScreenshot(activity.getWindow());
        assertNotNull("Screenshot capture must succeed", screenshot);
        try {
            boolean screenCenterInBounds = screenCenter[0] >= 0 && screenCenter[1] >= 0
                    && screenCenter[0] < screenshot.getWidth()
                    && screenCenter[1] < screenshot.getHeight();
            int screenCenterPixel = screenCenterInBounds
                    ? screenshot.getPixel(screenCenter[0], screenCenter[1]) : 0;
            boolean screenCenterMarkerVisible = screenCenterInBounds
                    && screenCenterPixel == Color.MAGENTA;
            String screenCenterPixelHex = screenCenterInBounds
                    ? Integer.toHexString(screenCenterPixel) : "outside";
            // Report only synthetic geometry and marker-match diagnostics; never log the screenshot.
            String geometry = "windowBitmap=" + screenshot.getWidth() + "x"
                    + screenshot.getHeight() + ", decor=" + decorGeometry[0] + "x"
                    + decorGeometry[1] + " at screen=" + decorGeometry[2] + ","
                    + decorGeometry[3] + ", localCenter=" + localCenter[0] + ","
                    + localCenter[1] + ", screenCenter=" + screenCenter[0] + ","
                    + screenCenter[1];
            String pixelDetails = " pixel=" + screenCenterPixelHex;
            assertTrue("Marker center must be inside the screenshot (" + geometry
                    + pixelDetails + ")",
                    localCenter[0] >= 0 && localCenter[1] >= 0
                            && localCenter[0] < screenshot.getWidth()
                            && localCenter[1] < screenshot.getHeight());
            int pixel = screenshot.getPixel(localCenter[0], localCenter[1]);
            boolean localMarkerVisible = pixel == Color.MAGENTA;
            Log.i("KotohaPrivacyTest", "expectedVisible=" + expectVisible
                    + ", windowSecure=" + isSecure(activity) + ", " + geometry
                    + ", localMarkerVisible=" + localMarkerVisible
                    + ", screenCenterMarkerVisible=" + screenCenterMarkerVisible);
            if (expectVisible) {
                assertEquals("Unsecured screenshot must show the synthetic marker (" + geometry
                        + ", localPixel=0x" + Integer.toHexString(pixel) + pixelDetails + ")",
                        Color.MAGENTA, pixel);
            } else {
                assertFalse("Secure screenshot must suppress the synthetic marker (" + geometry
                        + ", localPixel=0x" + Integer.toHexString(pixel) + pixelDetails + ")",
                        Color.MAGENTA == pixel);
            }
        } finally {
            // Keep captured pixels in memory only; never persist or log the image.
            screenshot.recycle();
        }
    }

    private static boolean isSecure(MainActivity activity) {
        return (activity.getWindow().getAttributes().flags
                & WindowManager.LayoutParams.FLAG_SECURE) != 0;
    }
}
