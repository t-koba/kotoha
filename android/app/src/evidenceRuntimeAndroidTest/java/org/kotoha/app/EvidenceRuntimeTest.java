package org.kotoha.app;

import android.test.InstrumentationTestCase;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/** Native teardown checks compiled only for the opt-in evidence-runtime target. */
@SuppressWarnings("deprecation")
public final class EvidenceRuntimeTest extends InstrumentationTestCase {
    public void testNativeFailureAndCancellationTearDownBeforePackageLeaseRelease()
            throws Throwable {
        ModelPackageTest fixtureOwner = new ModelPackageTest();
        fixtureOwner.injectInstrumentation(getInstrumentation());
        try (ModelPackageTest.StorageFixture f = fixtureOwner.new StorageFixture()) {
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "storePackage", f.args));
            String digest = (String) f.args.get("manifestDigest");
            ModelPackageStore store = new ModelPackageStore();
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, digest, ModelPackageTest.MODEL_ID,
                    (String) f.args.get("termsDigest"), new ModelPackageTest.StoreOperation());
            try {
                Class<?> pluginClass = Class.forName("org.kotoha.app.EvidenceModelRuntimePlugin");
                Object plugin = pluginClass.getDeclaredConstructor().newInstance();
                Method load = pluginClass.getDeclaredMethod("loadNativeRuntime");
                Method begin = pluginClass.getDeclaredMethod(
                        "nativeBegin", long.class, int.class, String.class, String.class,
                        String.class, long.class, String.class);
                Method end = pluginClass.getDeclaredMethod("nativeEnd", long.class, long.class);
                Method cancel = pluginClass.getDeclaredMethod("nativeCancel", long.class);
                Method translate = pluginClass.getDeclaredMethod(
                        "nativeTranslate", long.class, long.class, byte[].class, int.class);
                load.setAccessible(true);
                begin.setAccessible(true);
                end.setAccessible(true);
                cancel.setAccessible(true);
                translate.setAccessible(true);
                load.invoke(plugin);
                long assetReference = (Long) begin.invoke(
                        plugin, 501L, lease.getDescriptor().getFd(), digest,
                        ModelPackageTest.MODEL_ID, lease.getTermsDigest(),
                        lease.getWeightSize(), lease.getWeightSha256());
                assertTrue(assetReference > 0);
                try {
                    translate.invoke(plugin, 501L, assetReference + 1, new byte[] {1}, 1);
                    fail("asset references are scoped to their issuing job");
                } catch (InvocationTargetException expected) {
                    assertTrue(expected.getCause() instanceof IllegalStateException);
                    assertEquals("invalid_asset_reference", expected.getCause().getMessage());
                }
                try {
                    translate.invoke(plugin, 501L, assetReference, new byte[] {1}, 1);
                    fail("synthetic bytes are not a GGUF model");
                } catch (InvocationTargetException expected) {
                    assertTrue(expected.getCause() instanceof IllegalStateException);
                    assertEquals("native_load_failed", expected.getCause().getMessage());
                } finally {
                    assertEquals(Boolean.TRUE, end.invoke(plugin, 501L, assetReference));
                }
                long cancelledReference = (Long) begin.invoke(
                        plugin, 502L, lease.getDescriptor().getFd(), digest,
                        ModelPackageTest.MODEL_ID, lease.getTermsDigest(),
                        lease.getWeightSize(), lease.getWeightSha256());
                assertTrue(cancelledReference > 0);
                assertEquals(Boolean.TRUE, cancel.invoke(plugin, 502L));
                try {
                    translate.invoke(plugin, 502L, cancelledReference, new byte[] {1}, 1);
                    fail("cancelled native jobs must not load the model");
                } catch (InvocationTargetException expected) {
                    assertTrue(expected.getCause() instanceof IllegalStateException);
                    assertEquals("cancelled", expected.getCause().getMessage());
                } finally {
                    assertEquals(Boolean.TRUE, end.invoke(plugin, 502L, cancelledReference));
                }
            } finally {
                lease.close();
            }
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "deleteStored", f.key()));
        }
    }
}
