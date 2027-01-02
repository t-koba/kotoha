package org.kotoha.app;

import android.test.InstrumentationTestCase;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONObject;

/** Native lifecycle checks compiled only for the opt-in evidence-runtime target. */
@SuppressWarnings("deprecation")
public final class EvidenceRuntimeTest extends InstrumentationTestCase {
    private static final String INPUT_SNAPSHOT =
            "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";

    // Exact separately acquired PLaMo 3 Translate 0.8B Q4_K_M fixture
    // (pfnet/plamo-3-translate-0.8b-GGUF revision
    // 437115d67f543bcf630eac1cdc0735f8cdee4b2e), staged by CI.
    private static final String PLAMO_MODEL_SHA256 =
            "70891ec70dc7ab4205745a38307867c2881b99239f20327927633abfe4bc9ec6";
    private static final long PLAMO_MODEL_SIZE = 573126848L;

    private interface NativeCall {
        Object run() throws Throwable;
    }

    private static Method method(Class<?> type, String name, Class<?>... parameters)
            throws Exception {
        Method result = type.getDeclaredMethod(name, parameters);
        result.setAccessible(true);
        return result;
    }

    private static long[] nativeResourceLifecycle(Object plugin, Class<?> pluginClass)
            throws Exception {
        long[] counts = (long[]) method(pluginClass, "nativeResourceLifecycleSnapshot")
                .invoke(plugin);
        assertNotNull(counts);
        assertEquals(4, counts.length);
        return counts;
    }

    private static void expectNativeError(String code, NativeCall call) throws Throwable {
        try {
            call.run();
            fail("expected native error " + code);
        } catch (InvocationTargetException expected) {
            Throwable cause = expected.getCause();
            assertTrue("unexpected cause " + cause, cause instanceof IllegalStateException);
            assertEquals(code, cause.getMessage());
        }
    }

    private static void writeResourceProbeStatus(
            File file, String status, String phase, String failureCode) {
        try {
            JSONObject result = new JSONObject();
            result.put("schema_version", 3);
            result.put("status", status);
            if ("started".equals(status)) {
                result.put("process_id", android.os.Process.myPid());
            }
            if (phase != null) result.put("phase", phase);
            if (failureCode != null) result.put("failure_code", failureCode);
            Files.write(file.toPath(), result.toString().getBytes(StandardCharsets.UTF_8));
        } catch (Exception ignored) {
            // Keep diagnostic persistence from replacing the translation/probe failure.
        }
    }

    private static String resourceProbeFailureCode(Throwable failure) {
        Throwable cause = failure;
        while (cause instanceof InvocationTargetException && cause.getCause() != null) {
            cause = cause.getCause();
        }
        if (cause instanceof IllegalStateException) {
            String message = cause.getMessage();
            if (message != null) {
                switch (message) {
                    case "invalid_arguments":
                    case "invalid_weight_descriptor":
                    case "rss_unavailable":
                    case "buffer_type_unavailable":
                    case "buffer_breakdown_unavailable":
                    case "model_load_failed":
                    case "model_context_too_small":
                    case "context_create_failed":
                    case "allocation_failed":
                    case "probe_failed":
                        return message;
                    default:
                        break;
                }
            }
        }
        return "probe_failed";
    }

    private static byte[] requestJson(
            String jobId, String runId, String assetReference, String sourceText,
            String sourceLanguage, String targetLanguage, String inputSnapshot)
            throws Exception {
        return requestJson(jobId, runId, assetReference, sourceText,
                sourceLanguage, targetLanguage, inputSnapshot, 8, 2048, 128, 8);
    }

    private static byte[] requestJson(
            String jobId, String runId, String assetReference, String sourceText,
            String sourceLanguage, String targetLanguage, String inputSnapshot,
            Integer maxOutputTokens, Integer maxPromptTokens,
            Integer minimumOutputTokens, Integer outputTokensPerPromptToken)
            throws Exception {
        JSONObject segment = new JSONObject();
        if (inputSnapshot != null) segment.put("input_snapshot", inputSnapshot);
        segment.put("source_text", sourceText);
        segment.put("source_language", sourceLanguage);
        segment.put("target_language", targetLanguage);
        segment.put("prompt", sourceText);
        JSONObject request = new JSONObject();
        request.put("job_id", jobId);
        request.put("run_id", runId);
        request.put("asset_reference", assetReference);
        request.put("segments", new JSONArray().put(segment));
        if (maxOutputTokens != null) {
            request.put("max_output_tokens", maxOutputTokens);
        }
        if (maxPromptTokens != null || minimumOutputTokens != null ||
                outputTokensPerPromptToken != null) {
            JSONObject budget = new JSONObject();
            if (maxPromptTokens != null) {
                budget.put("max_prompt_tokens", maxPromptTokens);
            }
            if (minimumOutputTokens != null) {
                budget.put("minimum_output_tokens", minimumOutputTokens);
            }
            if (outputTokensPerPromptToken != null) {
                budget.put("output_tokens_per_prompt_token", outputTokensPerPromptToken);
            }
            request.put("generation_budget", budget);
        }
        return request.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static byte[] committedEvent(
            String jobId, String runId, String sourceText, String inputSnapshot)
            throws Exception {
        JSONObject payload = new JSONObject();
        payload.put("segment_id", "segment-1");
        if (inputSnapshot != null) payload.put("input_snapshot", inputSnapshot);
        payload.put("source_text", sourceText);
        payload.put("source_language", "de");
        JSONObject output = new JSONObject();
        output.put("language", "ar");
        output.put("text", "translated");
        output.put("result_ref", "translation-1");
        payload.put("outputs", new JSONArray().put(output));
        JSONObject event = new JSONObject();
        event.put("job_id", jobId);
        event.put("run_id", runId);
        event.put("sequence", 0);
        event.put("kind", "segment.committed");
        event.put("payload", payload);
        return event.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static void assertSnapshotEventValidation(Object plugin) throws Throwable {
        Class<?> pluginClass = plugin.getClass();
        Method parseEvent = method(pluginClass, "parseEvent",
                byte[].class, String.class, String.class, int.class, List.class);
        String text = "hello";
        Map<String, Object> segment = new HashMap<>();
        segment.put("promptUtf8", text.getBytes(StandardCharsets.UTF_8));
        segment.put("sourceText", text);
        segment.put("inputSnapshot", INPUT_SNAPSHOT);
        segment.put("sourceLanguage", "de");
        segment.put("targetLanguage", "ar");
        Object expected = method(pluginClass, "parseSegments", Object.class)
                .invoke(plugin, Collections.singletonList(segment));
        assertNotNull(expected);
        parseEvent.invoke(plugin,
                committedEvent("job-70", "run-70", text, INPUT_SNAPSHOT),
                "job-70", "run-70", 0, expected);
        String[] invalidSnapshots = {
                INPUT_SNAPSHOT.replace('0', '1'),
                INPUT_SNAPSHOT.toUpperCase(Locale.ROOT),
                INPUT_SNAPSHOT.substring(1),
                null,
        };
        for (String invalid : invalidSnapshots) {
            try {
                parseEvent.invoke(plugin,
                        committedEvent("job-70", "run-70", text, invalid),
                        "job-70", "run-70", 0, expected);
                fail("missing, malformed or mismatched snapshot must be rejected");
            } catch (InvocationTargetException expectedError) {
                assertTrue(expectedError.getCause() instanceof IllegalStateException);
                assertEquals("invalid_snapshot",
                        expectedError.getCause().getMessage());
            }
        }
    }

    private static void writeNumber(ByteArrayOutputStream out, long value, int bytes) {
        for (int i = 0; i < bytes; i++) {
            out.write((int) ((value >>> (8 * i)) & 0xff));
        }
    }

    private static void writeGgufString(ByteArrayOutputStream out, byte[] value) {
        writeNumber(out, value.length, 8);
        out.write(value, 0, value.length);
    }

    private static byte[] nulGgufFixture(boolean inKey) {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] key = "general.alignment".getBytes(StandardCharsets.UTF_8);
        byte[] invalid = "invalid".getBytes(StandardCharsets.UTF_8);
        byte[] name = "probe".getBytes(StandardCharsets.UTF_8);
        byte[] weight = "weight".getBytes(StandardCharsets.UTF_8);
        out.write("GGUF".getBytes(StandardCharsets.UTF_8), 0, 4);
        writeNumber(out, 3, 4);
        writeNumber(out, 1, 8);
        writeNumber(out, 1, 8);
        if (inKey) {
            writeNumber(out, key.length + 1 + invalid.length, 8);
            out.write(key, 0, key.length);
            out.write(0);
            out.write(invalid, 0, invalid.length);
        } else {
            writeGgufString(out, key);
        }
        writeNumber(out, 4, 4);
        writeNumber(out, 32, 4);
        if (inKey) {
            writeGgufString(out, "probe.weight".getBytes(StandardCharsets.UTF_8));
        } else {
            writeNumber(out, name.length + 1 + weight.length, 8);
            out.write(name, 0, name.length);
            out.write(0);
            out.write(weight, 0, weight.length);
        }
        writeNumber(out, 1, 4);
        writeNumber(out, 1, 8);
        writeNumber(out, 0, 4);
        writeNumber(out, 0, 8);
        int dataOffset = (out.size() + 31) & ~31;
        while (out.size() < dataOffset) out.write(0);
        writeNumber(out, 0, 4);
        return out.toByteArray();
    }

    private static byte[] pollEvent(
            Object plugin, Method poll, long jobHandle) throws Throwable {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(15);
        while (System.nanoTime() < deadline) {
            Object result = poll.invoke(plugin, jobHandle, 100, 1024 * 1024);
            if (result != null) return (byte[]) result;
        }
        fail("job did not produce an event");
        return null;
    }

    private static byte[] pollPreservingSmallBuffer(
            Object plugin, Method poll, long jobHandle) throws Throwable {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(15);
        String message = null;
        while (System.nanoTime() < deadline && message == null) {
            try {
                Object result = poll.invoke(plugin, jobHandle, 100, 1);
                assertNull("a one-byte buffer must not consume an event", result);
            } catch (InvocationTargetException expected) {
                Throwable cause = expected.getCause();
                assertTrue(cause instanceof IllegalStateException);
                message = cause.getMessage();
                assertTrue("expected buffer_too_small, got " + message,
                        message.startsWith("buffer_too_small:"));
            }
        }
        assertNotNull("terminal event did not arrive", message);
        int required = Integer.parseInt(message.substring("buffer_too_small:".length()));
        assertTrue(required > 1);
        Object result = poll.invoke(plugin, jobHandle, 100, required);
        assertNotNull("small buffer must preserve the queued event", result);
        byte[] event = (byte[]) result;
        assertEquals(required, event.length);
        return event;
    }

    private static int destroyJobWhenReady(
            Object plugin, Method destroy, long jobHandle) throws Throwable {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
        while (System.nanoTime() < deadline) {
            int status = ((Integer) destroy.invoke(plugin, jobHandle)).intValue();
            if (status == 0 || status != -6) return status;
            Thread.sleep(5);
        }
        return -6;
    }

    private static void assertPackageDeleteBusy(
            ModelPackageTest fixtureOwner, ModelPackageTest.StorageFixture f)
            throws Throwable {
        boolean rejected = false;
        try {
            fixtureOwner.succeeded(f.plugin, "deleteStored", f.key());
        } catch (AssertionError expected) {
            rejected = true;
        }
        assertTrue("package delete must be busy while its lease is open", rejected);
    }

    private static void assertNativeJobHandleSynchronization() throws Throwable {
        final AtomicInteger pendingCancels = new AtomicInteger();
        final AtomicLong pendingCancelHandle = new AtomicLong();
        final AtomicInteger pendingDestroys = new AtomicInteger();
        NativeJobActions pendingActions = new NativeJobActions() {
            @Override
            public boolean cancel(long handle) {
                pendingCancels.incrementAndGet();
                pendingCancelHandle.set(handle);
                return true;
            }

            @Override
            public int destroy(long handle) {
                pendingDestroys.incrementAndGet();
                return 0;
            }
        };
        NativeJobHandle pending = new NativeJobHandle(pendingActions);
        assertTrue("cancel before publication must be accepted", pending.requestCancel());
        assertEquals(0, pendingCancels.get());
        assertTrue(pending.isCancelled());
        pending.publish(11L);
        assertEquals(1, pendingCancels.get());
        assertEquals(11L, pendingCancelHandle.get());
        assertTrue("repeated cancel while live is idempotent", pending.requestCancel());
        assertEquals(2, pendingCancels.get());
        assertEquals(0, pending.destroyOnce());
        assertEquals(1, pendingDestroys.get());
        assertFalse("retired handle must reject cancellation", pending.requestCancel());
        pending.cancelIfRequested();
        assertEquals(2, pendingCancels.get());
        assertEquals(0, pending.destroyOnce());
        assertEquals(1, pendingDestroys.get());

        final CountDownLatch destroyEntered = new CountDownLatch(1);
        final CountDownLatch releaseDestroy = new CountDownLatch(1);
        final CountDownLatch cancelEntered = new CountDownLatch(1);
        final AtomicInteger concurrentCancels = new AtomicInteger();
        final AtomicInteger concurrentDestroys = new AtomicInteger();
        NativeJobActions orderedActions = new NativeJobActions() {
            @Override
            public boolean cancel(long handle) {
                concurrentCancels.incrementAndGet();
                cancelEntered.countDown();
                return true;
            }

            @Override
            public int destroy(long handle) {
                concurrentDestroys.incrementAndGet();
                destroyEntered.countDown();
                try {
                    if (!releaseDestroy.await(10, TimeUnit.SECONDS)) {
                        throw new AssertionError("destroy latch timed out");
                    }
                } catch (InterruptedException error) {
                    Thread.currentThread().interrupt();
                    throw new AssertionError("destroy interrupted", error);
                }
                return 0;
            }
        };
        final NativeJobHandle ordered = new NativeJobHandle(orderedActions);
        ordered.publish(23L);
        final AtomicReference<Throwable> destroyFailure = new AtomicReference<>();
        final AtomicReference<Throwable> cancelFailure = new AtomicReference<>();
        final AtomicReference<Boolean> cancelAccepted = new AtomicReference<>();

        Thread destroyer = new Thread(() -> {
            try {
                int status = ordered.destroyOnce();
                if (status != 0) throw new AssertionError("destroy status " + status);
            } catch (Throwable error) {
                destroyFailure.set(error);
            }
        }, "kotoha-test-destroy");
        Thread canceller = new Thread(() -> {
            try {
                cancelAccepted.set(ordered.requestCancel());
            } catch (Throwable error) {
                cancelFailure.set(error);
            }
        }, "kotoha-test-cancel");

        destroyer.start();
        assertTrue("destroy did not start",
                destroyEntered.await(10, TimeUnit.SECONDS));
        canceller.start();
        try {
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
            while (canceller.isAlive() && canceller.getState() != Thread.State.BLOCKED
                    && System.nanoTime() < deadline) {
                Thread.sleep(1);
            }
            assertEquals("cancel must block on the handle boundary",
                    Thread.State.BLOCKED, canceller.getState());
            assertEquals("cancel must not enter native while destroy holds the boundary",
                    0, concurrentCancels.get());
            assertEquals(1, cancelEntered.getCount());
        } finally {
            releaseDestroy.countDown();
            destroyer.join(TimeUnit.SECONDS.toMillis(10));
            canceller.join(TimeUnit.SECONDS.toMillis(10));
        }
        assertFalse("destroy thread did not finish", destroyer.isAlive());
        assertFalse("cancel thread did not finish", canceller.isAlive());
        if (destroyFailure.get() != null) throw destroyFailure.get();
        if (cancelFailure.get() != null) throw cancelFailure.get();
        assertEquals(1, concurrentDestroys.get());
        assertEquals("retired handle must not be cancelled", 0, concurrentCancels.get());
        assertEquals(Boolean.FALSE, cancelAccepted.get());
        assertFalse(ordered.isCancelled());
        assertEquals(0, ordered.destroyOnce());
        assertEquals(1, concurrentDestroys.get());
    }

    private static void assertWeightRejected(
            Class<?> pluginClass, Object plugin, long engine,
            ModelPackageTest fixtureOwner, byte[] bytes, boolean corrupt,
            String jobId, String runId) throws Throwable {
        try (ModelPackageTest.StorageFixture f =
                fixtureOwner.new StorageFixture(bytes)) {
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "storePackage", f.args));
            String digest = (String) f.args.get("manifestDigest");
            if (corrupt) {
                // Same length and still a GGUF with a NUL: digest must fail before parsing.
                bytes[bytes.length - 1] ^= 1;
                Files.write(new File(f.store, digest + "/package/" + ModelPackageTest.WEIGHTS_PATH)
                        .toPath(), bytes);
            }
            ModelPackageStore store = new ModelPackageStore();
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, digest, ModelPackageTest.MODEL_ID,
                    (String) f.args.get("termsDigest"),
                    ModelPackageStore.Provenance.DEPLOYMENT_SIGNED,
                    new ModelPackageTest.StoreOperation());
            try {
                Method begin = method(pluginClass, "nativeBegin",
                        String.class, int.class, String.class, String.class,
                        String.class, long.class, String.class);
                Method end = method(pluginClass, "nativeEnd", String.class, String.class);
                Method submit = method(pluginClass, "nativeSubmit", long.class, byte[].class);
                Method poll = method(pluginClass, "nativePollEvent",
                        long.class, int.class, int.class);
                Method destroyJob = method(pluginClass, "nativeDestroyJob", long.class);
                String reference = (String) begin.invoke(
                        plugin, jobId, lease.getDescriptor().getFd(), digest,
                        ModelPackageTest.MODEL_ID, lease.getTermsDigest(),
                        lease.getWeightSize(), lease.getWeightSha256());
                assertNotNull(reference);
                long job = (Long) submit.invoke(plugin, engine, requestJson(
                        jobId, runId, reference, "hello", "de", "ar", INPUT_SNAPSHOT));
                assertTrue(job != 0);
                byte[] event = pollEvent(plugin, poll, job);
                JSONObject json = new JSONObject(
                        new String(event, StandardCharsets.UTF_8));
                assertEquals(jobId, json.getString("job_id"));
                assertEquals("job.terminal", json.getString("kind"));
                JSONObject payload = json.getJSONObject("payload");
                assertEquals("failed", payload.getString("outcome"));
                assertEquals(corrupt ? "invalid_asset_reference" : "embedded_nul_rejected",
                        payload.getString("reason_code"));
                assertEquals(0, destroyJobWhenReady(plugin, destroyJob, job));
                assertEquals(Boolean.FALSE, end.invoke(plugin, jobId, reference));
            } finally {
                lease.close();
            }
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "deleteStored", f.key()));
        }
    }

    public void testNativeFailureAndCancellationTearDownBeforePackageLeaseRelease()
            throws Throwable {
        assertNativeJobHandleSynchronization();
        Class<?> pluginClass = Class.forName("org.kotoha.app.LocalTranslationRuntimePlugin");
        Object snapshotPlugin = pluginClass.getDeclaredConstructor().newInstance();
        assertSnapshotEventValidation(snapshotPlugin);
        ModelPackageTest fixtureOwner = new ModelPackageTest();
        fixtureOwner.injectInstrumentation(getInstrumentation());
        try (ModelPackageTest.StorageFixture f = fixtureOwner.new StorageFixture()) {
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "storePackage", f.args));
            String digest = (String) f.args.get("manifestDigest");
            ModelPackageStore store = new ModelPackageStore();
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, digest, ModelPackageTest.MODEL_ID,
                    (String) f.args.get("termsDigest"),
                    ModelPackageStore.Provenance.DEPLOYMENT_SIGNED,
                    new ModelPackageTest.StoreOperation());
            try {
                Object plugin = pluginClass.getDeclaredConstructor().newInstance();
                Method load = method(pluginClass, "loadNativeRuntime");
                Method createRuntime = method(pluginClass, "nativeCreateRuntime",
                        int.class, long.class, long.class, long.class, long.class);
                Method destroyRuntime = method(pluginClass, "nativeDestroyRuntime", long.class);
                Method createEngine = method(pluginClass, "nativeCreateEngine",
                        long.class, byte[].class);
                Method destroyEngine = method(pluginClass, "nativeDestroyEngine", long.class);
                Method begin = method(pluginClass, "nativeBegin",
                        String.class, int.class, String.class, String.class,
                        String.class, long.class, String.class);
                Method end = method(pluginClass, "nativeEnd", String.class, String.class);
                Method submit = method(pluginClass, "nativeSubmit", long.class, byte[].class);
                Method poll = method(pluginClass, "nativePollEvent",
                        long.class, int.class, int.class);
                Method cancel = method(pluginClass, "nativeCancel", long.class);
                Method destroyJob = method(pluginClass, "nativeDestroyJob", long.class);
                load.invoke(plugin);

                // A nonzero memory budget requests a hard bound the pinned
                // llama.cpp backend cannot enforce; zero explicitly caps nothing.
                final Object runtimePlugin = plugin;
                expectNativeError("unsupported_contract", () -> createRuntime.invoke(
                        runtimePlugin, 1, 1L, 1024L * 1024, 1024L * 1024, 0L));
                long runtime = (Long) createRuntime.invoke(
                        plugin, 1, 0L, 1024L * 1024, 1024L * 1024, 0L);
                assertTrue(runtime != 0);
                byte[] descriptor = ("{\"adapter_id\":\"llama.cpp\","
                        + "\"required_capabilities\":[\"translation.text\"]}")
                        .getBytes(StandardCharsets.UTF_8);
                long engine = (Long) createEngine.invoke(plugin, runtime, descriptor);
                assertTrue(engine != 0);

                // Invalid asset references fail closed without claiming the broker entry.
                String unclaimed = (String) begin.invoke(
                        plugin, "job-501", lease.getDescriptor().getFd(), digest,
                        ModelPackageTest.MODEL_ID, lease.getTermsDigest(),
                        lease.getWeightSize(), lease.getWeightSha256());
                assertNotNull(unclaimed);
                assertTrue(unclaimed.startsWith("asset-"));
                final long engineHandle = engine;
                final Object pluginRef = plugin;
                expectNativeError("invalid_argument", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-501", "run-501", unclaimed, "hello",
                                "de", "ar", INPUT_SNAPSHOT, null, null, null, null)));
                expectNativeError("invalid_argument", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-501", "run-501", unclaimed, "hello",
                                "de", "ar", INPUT_SNAPSHOT, 8, null, null, null)));
                expectNativeError("invalid_argument", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-501", "run-501", unclaimed, "hello",
                                "de", "ar", INPUT_SNAPSHOT, null, 0, 128, 8)));
                expectNativeError("invalid_argument", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-501", "run-501", unclaimed, "hello",
                                "de", "ar", INPUT_SNAPSHOT, null, 2048, 0, 8)));
                expectNativeError("invalid_argument", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-501", "run-501", unclaimed, "hello",
                                "de", "ar", INPUT_SNAPSHOT, null, 2048, 128, 0)));
                expectNativeError("invalid_asset_reference", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-501", "run-501", "asset-unknown", "hello",
                                "de", "ar", INPUT_SNAPSHOT)));
                expectNativeError("invalid_asset_reference", () -> submit.invoke(
                        pluginRef, engineHandle, requestJson(
                                "job-502", "run-502", unclaimed, "hello",
                                "de", "ar", INPUT_SNAPSHOT)));
                for (String invalidSnapshot : new String[] {
                        INPUT_SNAPSHOT.toUpperCase(Locale.ROOT),
                        INPUT_SNAPSHOT.substring(1),
                        null,
                }) {
                    expectNativeError("invalid_argument", () -> submit.invoke(
                            pluginRef, engineHandle, requestJson(
                                    "job-501", "run-501", unclaimed, "hello",
                                    "de", "ar", invalidSnapshot)));
                }
                assertEquals(Boolean.TRUE, end.invoke(plugin, "job-501", unclaimed));
                assertEquals(Boolean.FALSE, end.invoke(plugin, "job-501", unclaimed));

                // Failure with the synthetic package: event backpressure/drain and teardown.
                String failReference = (String) begin.invoke(
                        plugin, "job-502", lease.getDescriptor().getFd(), digest,
                        ModelPackageTest.MODEL_ID, lease.getTermsDigest(),
                        lease.getWeightSize(), lease.getWeightSha256());
                assertNotNull(failReference);
                long failJob = (Long) submit.invoke(plugin, engine, requestJson(
                        "job-502", "run-502", failReference, "hello", "de", "ar",
                        INPUT_SNAPSHOT));
                assertTrue(failJob != 0);
                assertEquals(-6, ((Integer) destroyEngine.invoke(plugin, engine)).intValue());
                assertEquals(Boolean.FALSE, end.invoke(plugin, "job-502", failReference));
                assertEquals(-6, ((Integer) destroyJob.invoke(plugin, failJob)).intValue());
                byte[] failedEvent = pollPreservingSmallBuffer(plugin, poll, failJob);
                JSONObject failedJson = new JSONObject(
                        new String(failedEvent, StandardCharsets.UTF_8));
                assertEquals("job-502", failedJson.getString("job_id"));
                assertEquals("run-502", failedJson.getString("run_id"));
                assertEquals(0, failedJson.getInt("sequence"));
                assertEquals("job.terminal", failedJson.getString("kind"));
                JSONObject failedPayload = failedJson.getJSONObject("payload");
                assertEquals("failed", failedPayload.getString("outcome"));
                assertEquals(0, failedPayload.getJSONArray("result_refs").length());
                assertTrue(failedPayload.getString("reason_code").matches("^[a-z][a-z0-9._-]*$"));
                String failedReason = failedPayload.getString("reason_code");
                assertNull("draining the terminal event leaves the queue empty",
                        poll.invoke(plugin, failJob, 0, 4096));
                assertEquals(0, destroyJobWhenReady(plugin, destroyJob, failJob));
                assertEquals(Boolean.FALSE, end.invoke(plugin, "job-502", failReference));
                assertPackageDeleteBusy(fixtureOwner, f);

                // Cooperative cancellation is idempotent; the terminal event is
                // well formed whichever side wins the race with the worker.
                String cancelReference = (String) begin.invoke(
                        plugin, "job-503", lease.getDescriptor().getFd(), digest,
                        ModelPackageTest.MODEL_ID, lease.getTermsDigest(),
                        lease.getWeightSize(), lease.getWeightSha256());
                assertNotNull(cancelReference);
                long cancelJob = (Long) submit.invoke(plugin, engine, requestJson(
                        "job-503", "run-503", cancelReference, "hello", "de", "ar",
                        INPUT_SNAPSHOT));
                assertTrue(cancelJob != 0);
                assertEquals(Boolean.TRUE, cancel.invoke(plugin, cancelJob));
                assertEquals(Boolean.TRUE, cancel.invoke(plugin, cancelJob));
                byte[] terminalEvent = pollEvent(plugin, poll, cancelJob);
                JSONObject terminalJson = new JSONObject(
                        new String(terminalEvent, StandardCharsets.UTF_8));
                assertEquals("job-503", terminalJson.getString("job_id"));
                assertEquals("run-503", terminalJson.getString("run_id"));
                assertEquals(0, terminalJson.getInt("sequence"));
                assertEquals("job.terminal", terminalJson.getString("kind"));
                JSONObject terminalPayload = terminalJson.getJSONObject("payload");
                String terminalOutcome = terminalPayload.getString("outcome");
                assertTrue("unexpected terminal outcome " + terminalOutcome,
                        terminalOutcome.equals("cancelled")
                                || terminalOutcome.equals("failed"));
                if (terminalOutcome.equals("cancelled")) {
                    assertEquals("cancelled", terminalPayload.getString("reason_code"));
                } else {
                    // The synthetic package failed before the cancel arrived.
                    assertEquals(failedReason, terminalPayload.getString("reason_code"));
                }
                assertEquals(0, terminalPayload.getJSONArray("result_refs").length());
                assertEquals(0, destroyJobWhenReady(plugin, destroyJob, cancelJob));
                assertEquals(Boolean.FALSE, end.invoke(plugin, "job-503", cancelReference));
                assertPackageDeleteBusy(fixtureOwner, f);

                assertWeightRejected(
                        pluginClass, plugin, engine, fixtureOwner, nulGgufFixture(true), false,
                        "job-504", "run-504");
                assertWeightRejected(
                        pluginClass, plugin, engine, fixtureOwner, nulGgufFixture(false), false,
                        "job-505", "run-505");
                assertWeightRejected(
                        pluginClass, plugin, engine, fixtureOwner, nulGgufFixture(true), true,
                        "job-506", "run-506");
                assertEquals(0, ((Integer) destroyEngine.invoke(plugin, engine)).intValue());
                assertEquals(0, ((Integer) destroyRuntime.invoke(plugin, runtime)).intValue());
            } finally {
                lease.close();
            }
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "deleteStored", f.key()));
        }
    }

    private static byte[] plamoBatchRequest(
            String jobId, String runId, String assetReference,
            String[] sourceTexts, String[] sourceLanguages,
            String[] targetLanguages) throws Exception {
        JSONObject request = new JSONObject();
        request.put("job_id", jobId);
        request.put("run_id", runId);
        request.put("asset_reference", assetReference);
        JSONArray segments = new JSONArray();
        for (int i = 0; i < sourceTexts.length; i++) {
            JSONObject segment = new JSONObject();
            segment.put("input_snapshot", INPUT_SNAPSHOT);
            segment.put("source_text", sourceTexts[i]);
            segment.put("source_language", sourceLanguages[i]);
            segment.put("target_language", targetLanguages[i]);
            segment.put("prompt", pfml3Prompt(
                    sourceLanguages[i], targetLanguages[i], sourceTexts[i]));
            segments.put(segment);
        }
        request.put("segments", segments);
        // The direct JNI request must satisfy the native contract and mirror
        // the Android PLaMo route's per-job output policy.
        request.put(
                "generation_budget",
                new JSONObject()
                        .put("max_prompt_tokens", 4096)
                        .put("minimum_output_tokens", 96)
                        .put("output_tokens_per_prompt_token", 6));
        JSONArray stops = new JSONArray();
        stops.put("<|plamo:tag|>");
        stops.put("<|plamo:bos|>");
        request.put("stop_strings", stops);
        return request.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static String pfml3Prompt(
            String sourceLanguage, String targetLanguage, String text) {
        // Mirrors Pfml3Prompt.translation for one explicit language pair;
        // the runtime tokenizer owns the vocabulary BOS framing.
        return "<|plamo:tag|>dataset<|plamo:msg|>translation"
                + "<|plamo:tag|>input<|plamo:key|>lang<|plamo:val|>" + sourceLanguage
                + "<|plamo:msg|>" + text
                + "<|plamo:tag|>output<|plamo:key|>lang<|plamo:val|>" + targetLanguage
                + "<|plamo:msg|>";
    }

    private static final class F01Case {
        final String id;
        final String category;
        final String source;
        final List<String> acceptedExamples;
        final List<String> reversedExamples;
        final List<Pattern> requiredPatterns;
        final List<Pattern> reversedPatterns;

        F01Case(
                String id, String category, String source,
                List<String> acceptedExamples, List<String> reversedExamples,
                List<Pattern> requiredPatterns, List<Pattern> reversedPatterns) {
            this.id = id;
            this.category = category;
            this.source = source;
            this.acceptedExamples = acceptedExamples;
            this.reversedExamples = reversedExamples;
            this.requiredPatterns = requiredPatterns;
            this.reversedPatterns = reversedPatterns;
        }
    }

    private static final class F01Direction {
        final String id;
        final String sourceLanguage;
        final String targetLanguage;
        final String formRequest;
        final List<F01Case> cases;

        F01Direction(
                String id, String sourceLanguage, String targetLanguage,
                String formRequest, List<F01Case> cases) {
            this.id = id;
            this.sourceLanguage = sourceLanguage;
            this.targetLanguage = targetLanguage;
            this.formRequest = formRequest;
            this.cases = cases;
        }
    }

    private static final class F01UnassessedDirection {
        final String id;
        final String sourceLanguage;
        final String targetLanguage;
        final String reasonCode;

        F01UnassessedDirection(
                String id, String sourceLanguage, String targetLanguage,
                String reasonCode) {
            this.id = id;
            this.sourceLanguage = sourceLanguage;
            this.targetLanguage = targetLanguage;
            this.reasonCode = reasonCode;
        }
    }

    private static final class F01Vector {
        final String id;
        final List<F01Direction> directions;
        final List<F01UnassessedDirection> unassessedDirections;

        F01Vector(
                String id, List<F01Direction> directions,
                List<F01UnassessedDirection> unassessedDirections) {
            this.id = id;
            this.directions = directions;
            this.unassessedDirections = unassessedDirections;
        }
    }

    private static List<Pattern> f01Patterns(JSONArray values) throws Exception {
        List<Pattern> result = new ArrayList<>();
        for (int i = 0; i < values.length(); i++) {
            result.add(Pattern.compile(
                    values.getString(i), Pattern.CASE_INSENSITIVE | Pattern.UNICODE_CASE));
        }
        if (result.isEmpty()) throw new IllegalArgumentException("empty F01 rule set");
        return Collections.unmodifiableList(result);
    }

    private static List<String> f01Examples(JSONArray values) throws Exception {
        List<String> result = new ArrayList<>();
        Set<String> unique = new HashSet<>();
        for (int i = 0; i < values.length(); i++) {
            String example = values.getString(i);
            if (example.trim().isEmpty() || !unique.add(example)) {
                throw new IllegalArgumentException("invalid F01 example set");
            }
            result.add(example);
        }
        if (result.isEmpty()) throw new IllegalArgumentException("empty F01 example set");
        return Collections.unmodifiableList(result);
    }

    private static F01Vector readF01Vector(android.content.Context context) throws Exception {
        String encoded;
        try (InputStream input = context.getAssets().open("f01-meaning-vector-v3.json");
                ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int count;
            while ((count = input.read(buffer)) != -1) {
                output.write(buffer, 0, count);
            }
            encoded = new String(output.toByteArray(), StandardCharsets.UTF_8);
        }
        JSONObject root = new JSONObject(encoded);
        if (root.getInt("schema_version") != 3) {
            throw new IllegalArgumentException("unsupported F01 vector schema");
        }
        String vectorId = root.getString("vector_id");
        if (!"f01-meaning-v3".equals(vectorId)) {
            throw new IllegalArgumentException("unexpected F01 vector id");
        }
        List<F01Direction> directions = new ArrayList<>();
        List<F01UnassessedDirection> unassessed = new ArrayList<>();
        Set<String> ids = new HashSet<>();
        Set<String> directionIds = new HashSet<>();
        Set<String> expectedCategories = new HashSet<>();
        Collections.addAll(expectedCategories, "quantity_unit", "date", "proper_name",
                "negation", "agent_patient_roles", "condition", "comparison", "prohibition");
        JSONArray directionRows = root.getJSONArray("directions");
        for (int i = 0; i < directionRows.length(); i++) {
            JSONObject row = directionRows.getJSONObject(i);
            String directionId = row.getString("id");
            String sourceLanguage = row.getString("source_language");
            String targetLanguage = row.getString("target_language");
            String formRequest = row.getString("form_request");
            boolean enJa = "en-ja".equals(directionId) &&
                    "en".equals(sourceLanguage) && "ja".equals(targetLanguage);
            boolean jaEn = "ja-en".equals(directionId) &&
                    "ja".equals(sourceLanguage) && "en".equals(targetLanguage);
            boolean enGu = "en-gu".equals(directionId) &&
                    "en".equals(sourceLanguage) && "gu".equals(targetLanguage);
            boolean enMl = "en-ml".equals(directionId) &&
                    "en".equals(sourceLanguage) && "ml".equals(targetLanguage);
            if ((!enJa && !jaEn && !enGu && !enMl) || !directionIds.add(directionId) ||
                    !"none".equals(formRequest)) {
                throw new IllegalArgumentException("unexpected F01 assessed direction");
            }
            List<F01Case> cases = new ArrayList<>();
            Set<String> categories = new HashSet<>();
            JSONArray caseRows = row.getJSONArray("cases");
            for (int j = 0; j < caseRows.length(); j++) {
                JSONObject item = caseRows.getJSONObject(j);
                String id = item.getString("id");
                String category = item.getString("category");
                if (!ids.add(id) || !categories.add(category) ||
                        !id.startsWith(directionId + "-")) {
                    throw new IllegalArgumentException("duplicate or invalid F01 case");
                }
                F01Case testCase = new F01Case(
                        id, category, item.getString("source"),
                        f01Examples(item.getJSONArray("accepted_examples")),
                        f01Examples(item.getJSONArray("reversed_examples")),
                        f01Patterns(item.getJSONArray("required_patterns")),
                        f01Patterns(item.getJSONArray("reversed_patterns")));
                for (String example : testCase.acceptedExamples) {
                    if (!"preserved".equals(classifyF01(testCase, example))) {
                        throw new IllegalArgumentException("invalid F01 accepted example");
                    }
                }
                for (String example : testCase.reversedExamples) {
                    if (!"reversed".equals(classifyF01(testCase, example))) {
                        throw new IllegalArgumentException("invalid F01 reversed example");
                    }
                }
                cases.add(testCase);
            }
            if (cases.size() != 8 || !categories.equals(expectedCategories)) {
                throw new IllegalArgumentException("incomplete F01 vector direction");
            }
            directions.add(new F01Direction(
                    directionId, sourceLanguage, targetLanguage, formRequest,
                    Collections.unmodifiableList(cases)));
        }
        JSONArray unassessedRows = root.getJSONArray("unassessed_directions");
        Set<String> unassessedIds = new HashSet<>();
        for (int i = 0; i < unassessedRows.length(); i++) {
            JSONObject row = unassessedRows.getJSONObject(i);
            String id = row.getString("id");
            String sourceLanguage = row.getString("source_language");
            String targetLanguage = row.getString("target_language");
            String reasonCode = row.getString("reason_code");
            boolean enGu = "en-gu".equals(id) && "en".equals(sourceLanguage) &&
                    "gu".equals(targetLanguage);
            boolean enMl = "en-ml".equals(id) && "en".equals(sourceLanguage) &&
                    "ml".equals(targetLanguage);
            if ((!enGu && !enMl) || !unassessedIds.add(id) ||
                    !"no_reliable_vector".equals(reasonCode)) {
                throw new IllegalArgumentException("unexpected F01 unassessed direction");
            }
            unassessed.add(new F01UnassessedDirection(
                    id, sourceLanguage, targetLanguage, reasonCode));
        }
        Set<String> expectedDirectionIds = new HashSet<>();
        Collections.addAll(expectedDirectionIds, "en-ja", "ja-en", "en-gu", "en-ml");
        Set<String> expectedUnassessedIds = new HashSet<>();
        if (!directionIds.equals(expectedDirectionIds) ||
                !unassessedIds.equals(expectedUnassessedIds)) {
            throw new IllegalArgumentException("unexpected F01 direction coverage");
        }
        return new F01Vector(
                vectorId, Collections.unmodifiableList(directions),
                Collections.unmodifiableList(unassessed));
    }

    private static String classifyF01(F01Case testCase, String output) {
        String normalized = output == null ? "" : output.trim().replaceAll("\\s+", " ");
        if (normalized.isEmpty()) return "missing_output";
        for (Pattern pattern : testCase.reversedPatterns) {
            if (pattern.matcher(normalized).find()) return "reversed";
        }
        for (Pattern pattern : testCase.requiredPatterns) {
            if (!pattern.matcher(normalized).find()) return "omitted_or_unmatched";
        }
        return "preserved";
    }

    private static JSONObject buildF01Report(
            F01Vector vector, Map<String, String[]> outputsByDirection,
            List<F01UnassessedDirection> runtimeUnassessed) throws Exception {
        Set<String> expectedIds = new HashSet<>();
        for (F01Direction direction : vector.directions) expectedIds.add(direction.id);
        for (Map.Entry<String, String[]> entry : outputsByDirection.entrySet()) {
            if (!expectedIds.contains(entry.getKey()) || entry.getValue() == null) {
                throw new IllegalArgumentException("unexpected F01 direction output");
            }
        }
        List<F01UnassessedDirection> unassessed =
                new ArrayList<>(vector.unassessedDirections);
        unassessed.addAll(runtimeUnassessed);
        Map<String, String> reasons = new HashMap<>();
        for (F01UnassessedDirection direction : unassessed) {
            if (!expectedIds.contains(direction.id) ||
                    reasons.put(direction.id, direction.reasonCode) != null ||
                    (!"inference_failed".equals(direction.reasonCode) &&
                            !"inference_not_attempted".equals(direction.reasonCode) &&
                            !"route_not_configured".equals(direction.reasonCode))) {
                throw new IllegalArgumentException("invalid F01 unassessed direction");
            }
        }
        boolean stopped = false;
        boolean previousFailed = false;
        boolean failed = false;
        List<String> expectedUnassessedOrder = new ArrayList<>();
        for (F01Direction direction : vector.directions) {
            boolean hasOutput = outputsByDirection.containsKey(direction.id);
            String reason = reasons.get(direction.id);
            if (hasOutput == (reason != null)) {
                throw new IllegalArgumentException("incomplete F01 direction result");
            }
            if (hasOutput) {
                if (stopped) {
                    throw new IllegalArgumentException("F01 output followed an unattempted direction");
                }
                previousFailed = false;
                continue;
            }

            expectedUnassessedOrder.add(direction.id);
            // Route exclusions do not stop attempts in later configured directions.
            if ("inference_failed".equals(reason)) {
                if (stopped) {
                    throw new IllegalArgumentException("F01 failure followed an unattempted direction");
                }
                previousFailed = true;
                failed = true;
            } else if ("inference_not_attempted".equals(reason)) {
                if (!previousFailed && !stopped) {
                    throw new IllegalArgumentException("missing F01 failure before unattempted direction");
                }
                stopped = true;
                previousFailed = false;
            }
        }
        List<String> actualUnassessedOrder = new ArrayList<>();
        for (F01UnassessedDirection direction : unassessed) {
            actualUnassessedOrder.add(direction.id);
        }
        if (!actualUnassessedOrder.equals(expectedUnassessedOrder)) {
            throw new IllegalArgumentException("F01 unassessed directions are out of order");
        }
        boolean onlyRouteExclusions = !unassessed.isEmpty();
        for (F01UnassessedDirection direction : unassessed) {
            if (!"route_not_configured".equals(direction.reasonCode)) {
                onlyRouteExclusions = false;
            }
        }
        if (!unassessed.isEmpty() && !failed && !onlyRouteExclusions) {
            throw new IllegalArgumentException(
                    "F01 unassessed directions require failure or policy exclusion");
        }
        JSONObject report = new JSONObject();
        report.put("schema_version", 4);
        report.put("vector_id", vector.id);
        report.put("model_id", "plamo-3-translate-0.8b");
        report.put("model_sha256", PLAMO_MODEL_SHA256);
        JSONArray directionRows = new JSONArray();
        for (F01Direction direction : vector.directions) {
            String[] outputs = outputsByDirection.get(direction.id);
            if (outputs == null) continue;
            if (outputs.length != direction.cases.size()) {
                throw new IllegalArgumentException("F01 output count does not match direction");
            }
            JSONArray caseRows = new JSONArray();
            int preserved = 0;
            int reversed = 0;
            int incomplete = 0;
            for (int i = 0; i < direction.cases.size(); i++) {
                F01Case testCase = direction.cases.get(i);
                String status = classifyF01(testCase, outputs[i]);
                if ("preserved".equals(status)) preserved++;
                else if ("reversed".equals(status)) reversed++;
                else incomplete++;
                JSONObject caseResult = new JSONObject();
                caseResult.put("id", testCase.id);
                caseResult.put("category", testCase.category);
                caseResult.put("meaning_status", status);
                caseResult.put("form_status", "not_requested");
                caseRows.put(caseResult);
            }
            JSONObject directionResult = new JSONObject();
            directionResult.put("id", direction.id);
            directionResult.put("source_language", direction.sourceLanguage);
            directionResult.put("target_language", direction.targetLanguage);
            directionResult.put("assessment_status", "assessed");
            directionResult.put("form_status", "not_requested");
            directionResult.put("case_count", direction.cases.size());
            directionResult.put("preserved_count", preserved);
            directionResult.put("reversed_count", reversed);
            directionResult.put("incomplete_count", incomplete);
            directionResult.put("cases", caseRows);
            directionRows.put(directionResult);
        }
        JSONArray unassessedRows = new JSONArray();
        for (F01UnassessedDirection direction : unassessed) {
            JSONObject directionResult = new JSONObject();
            directionResult.put("id", direction.id);
            directionResult.put("source_language", direction.sourceLanguage);
            directionResult.put("target_language", direction.targetLanguage);
            directionResult.put("assessment_status", "not_assessed");
            directionResult.put("form_status", "not_requested");
            directionResult.put("reason_code", direction.reasonCode);
            unassessedRows.put(directionResult);
        }
        report.put("directions", directionRows);
        report.put("unassessed_directions", unassessedRows);
        return report;
    }

    /** A direction result, unlike a harness or cleanup failure, may be unassessed. */
    private static final class F01TerminalInferenceFailure extends Exception {
        F01TerminalInferenceFailure() {
            super("PLaMo F01 direction inference failed");
        }
    }

    private static final class F01BatchFailure extends Exception {
        final boolean cleanupConfirmed;
        final String failureStage;
        final int committedSegments;
        final int totalSegments;

        F01BatchFailure(Throwable cause, boolean cleanupConfirmed, String failureStage,
                int committedSegments, int totalSegments) {
            super("PLaMo F01 direction failed", cause);
            this.cleanupConfirmed = cleanupConfirmed;
            this.failureStage = failureStage;
            this.committedSegments = committedSegments;
            this.totalSegments = totalSegments;
        }
    }

    private static boolean isRecoverableF01Failure(F01BatchFailure failure) {
        return failure.cleanupConfirmed &&
                failure.getCause() instanceof F01TerminalInferenceFailure;
    }

    /** The evidence-only route policy; the remaining F01 directions are diagnostics. */
    private static boolean isConfiguredPlamoRouteDirection(String directionId) {
        return "en-ja".equals(directionId) || "ja-en".equals(directionId);
    }

    private static final class F01FailureDiagnostic {
        final String directionId;
        final String failureCategory;
        final String cleanupStatus;
        final String failureStage;
        final int committedSegments;
        final int totalSegments;

        F01FailureDiagnostic(String directionId, String failureCategory,
                String cleanupStatus, String failureStage,
                int committedSegments, int totalSegments) {
            this.directionId = directionId;
            this.failureCategory = failureCategory;
            this.cleanupStatus = cleanupStatus;
            this.failureStage = failureStage;
            this.committedSegments = committedSegments;
            this.totalSegments = totalSegments;
        }
    }

    private static F01FailureDiagnostic f01FailureDiagnostic(
            String directionId, F01BatchFailure failure) {
        String category;
        if (!failure.cleanupConfirmed) {
            category = "cleanup_unconfirmed";
        } else if ("poll_deadline".equals(failure.failureStage)) {
            category = "deadline_exceeded";
        } else if (isRecoverableF01Failure(failure)) {
            category = "native_terminal_failed";
        } else {
            category = "harness_or_protocol_failed";
        }
        return new F01FailureDiagnostic(
                directionId, category,
                failure.cleanupConfirmed ? "confirmed" : "unconfirmed",
                isRecoverableF01Failure(failure) ? "native_terminal" : failure.failureStage,
                failure.committedSegments, failure.totalSegments);
    }

    private static JSONObject buildF01FailureStatus(
            List<F01FailureDiagnostic> diagnostics) throws Exception {
        JSONObject status = new JSONObject();
        status.put("schema_version", 3);
        JSONArray failures = new JSONArray();
        for (F01FailureDiagnostic diagnostic : diagnostics) {
            JSONObject failure = new JSONObject();
            failure.put("direction_id", diagnostic.directionId);
            failure.put("failure_category", diagnostic.failureCategory);
            failure.put("cleanup_status", diagnostic.cleanupStatus);
            failure.put("failure_stage", diagnostic.failureStage);
            failure.put("committed_segments", diagnostic.committedSegments);
            failure.put("total_segments", diagnostic.totalSegments);
            failures.put(failure);
        }
        status.put("failures", failures);
        return status;
    }

    private static boolean drainPlamoTerminal(
            Object plugin, Method poll, long job) throws Throwable {
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10);
        while (System.nanoTime() < deadline) {
            Object result = poll.invoke(plugin, job, 1000, 1024 * 1024);
            if (result == null) continue;
            JSONObject event;
            try {
                event = new JSONObject(new String((byte[]) result, StandardCharsets.UTF_8));
            } catch (Exception malformedEvent) {
                return false;
            }
            if ("job.terminal".equals(event.optString("kind"))) return true;
        }
        return false;
    }

    private static String[] runPlamoBatch(
            Object plugin, Class<?> pluginClass, long engine,
            ModelPackageStore.RuntimeWeightLease lease, String manifestDigest,
            String modelId, String jobId, String runId, String[] sourceTexts,
            String[] sourceLanguages, String[] targetLanguages, int timeoutSeconds)
            throws F01BatchFailure {
        String reference = null;
        long job = 0;
        boolean terminal = false;
        boolean cleanupConfirmed = true;
        String[] committedTexts = new String[sourceTexts.length];
        boolean[] committed = new boolean[sourceTexts.length];
        Throwable failure = null;
        String failureStage = "setup";
        Method end = null;
        Method destroyJob = null;
        Method cancel = null;
        Method poll = null;
        try {
            assertTrue(sourceTexts.length > 0);
            assertEquals(sourceTexts.length, sourceLanguages.length);
            assertEquals(sourceTexts.length, targetLanguages.length);
            Method begin = method(pluginClass, "nativeBegin",
                    String.class, int.class, String.class, String.class,
                    String.class, long.class, String.class);
            end = method(pluginClass, "nativeEnd", String.class, String.class);
            Method submit = method(pluginClass, "nativeSubmit", long.class, byte[].class);
            poll = method(pluginClass, "nativePollEvent",
                    long.class, int.class, int.class);
            destroyJob = method(pluginClass, "nativeDestroyJob", long.class);
            cancel = method(pluginClass, "nativeCancel", long.class);
            reference = (String) begin.invoke(
                    plugin, jobId, lease.getDescriptor().getFd(), manifestDigest,
                    modelId, lease.getTermsDigest(),
                    lease.getWeightSize(), lease.getWeightSha256());
            assertNotNull(reference);
            job = (Long) submit.invoke(plugin, engine, plamoBatchRequest(
                    jobId, runId, reference, sourceTexts, sourceLanguages,
                    targetLanguages));
            assertTrue(job != 0);
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(timeoutSeconds);
            while (!terminal) {
                failureStage = "event_poll";
                Object result = poll.invoke(plugin, job, 1000, 1024 * 1024);
                if (result == null) {
                    failureStage = "poll_deadline";
                    assertTrue("PLaMo batch job did not finish within its deadline",
                            System.nanoTime() < deadline);
                    continue;
                }
                failureStage = "event_shape";
                JSONObject event;
                try {
                    event = new JSONObject(new String((byte[]) result, StandardCharsets.UTF_8));
                } catch (Exception malformedEvent) {
                    fail("invalid PLaMo event JSON");
                    return new String[0];
                }
                assertEquals(jobId, event.getString("job_id"));
                String kind = event.getString("kind");
                if ("segment.committed".equals(kind)) {
                    JSONObject payload = event.getJSONObject("payload");
                    String segmentId = payload.getString("segment_id");
                    int index = Integer.parseInt(segmentId.substring("segment-".length())) - 1;
                    assertTrue("unexpected PLaMo segment index",
                            index >= 0 && index < sourceTexts.length);
                    assertFalse(committed[index]);
                    assertEquals(INPUT_SNAPSHOT, payload.getString("input_snapshot"));
                    assertEquals(sourceTexts[index], payload.getString("source_text"));
                    assertEquals(sourceLanguages[index],
                            payload.getString("source_language"));
                    JSONObject output = payload.getJSONArray("outputs").getJSONObject(0);
                    assertEquals(targetLanguages[index], output.getString("language"));
                    assertEquals("translation-" + (index + 1),
                            output.getString("result_ref"));
                    committedTexts[index] = output.getString("text");
                    committed[index] = true;
                } else if ("job.terminal".equals(kind)) {
                    terminal = true;
                    JSONObject payload = event.getJSONObject("payload");
                    String outcome = payload.getString("outcome");
                    JSONArray refs = payload.getJSONArray("result_refs");
                    if ("failed".equals(outcome)) {
                        int committedCount = 0;
                        for (boolean wasCommitted : committed) {
                            if (wasCommitted) committedCount++;
                        }
                        assertEquals(committedCount, refs.length());
                        int referenceIndex = 0;
                        for (int i = 0; i < committed.length; i++) {
                            if (committed[i]) {
                                assertEquals("translation-" + (i + 1),
                                        refs.getString(referenceIndex++));
                            }
                        }
                        assertTrue("failed PLaMo job has no reason code",
                                payload.has("reason_code"));
                        assertFalse("failed PLaMo job has an empty reason code",
                                payload.getString("reason_code").trim().isEmpty());
                        throw new F01TerminalInferenceFailure();
                    }
                    assertEquals("succeeded", outcome);
                    assertEquals(sourceTexts.length, refs.length());
                    for (int i = 0; i < sourceTexts.length; i++) {
                        assertEquals("translation-" + (i + 1), refs.getString(i));
                    }
                } else {
                    fail("unexpected PLaMo job event kind");
                }
            }
            failureStage = "output_text";
            for (int i = 0; i < sourceTexts.length; i++) {
                assertTrue("missing committed segment " + (i + 1), committed[i]);
                assertNotNull(committedTexts[i]);
                assertFalse("PLaMo output kept a control token",
                        committedTexts[i].contains("<|plamo:"));
            }
        } catch (Throwable batchError) {
            failure = batchError;
        }

        if (job != 0 && !terminal) {
            try {
                cancel.invoke(plugin, job);
                terminal = drainPlamoTerminal(plugin, poll, job);
                if (!terminal) throw new AssertionError("PLaMo job cleanup did not reach terminal state");
            } catch (Throwable cleanupError) {
                cleanupConfirmed = false;
                failureStage = "cleanup";
                if (failure == null) failure = cleanupError;
                else failure.addSuppressed(cleanupError);
            }
        }
        if (job != 0 && terminal) {
            try {
                int status = destroyJobWhenReady(plugin, destroyJob, job);
                if (status != 0) throw new AssertionError("PLaMo job cleanup failed");
            } catch (Throwable cleanupError) {
                cleanupConfirmed = false;
                failureStage = "cleanup";
                if (failure == null) failure = cleanupError;
                else failure.addSuppressed(cleanupError);
            }
        } else if (job != 0) {
            cleanupConfirmed = false;
        }
        if (reference != null && end != null) {
            try {
                Boolean released = (Boolean) end.invoke(plugin, jobId, reference);
                Boolean expected = job == 0 ? Boolean.TRUE : Boolean.FALSE;
                if (!expected.equals(released)) {
                    throw new AssertionError("PLaMo asset cleanup failed");
                }
            } catch (Throwable cleanupError) {
                cleanupConfirmed = false;
                failureStage = "cleanup";
                if (failure == null) failure = cleanupError;
                else failure.addSuppressed(cleanupError);
            }
        }
        if (failure != null) {
            int committedCount = 0;
            for (boolean isCommitted : committed) {
                if (isCommitted) committedCount++;
            }
            throw new F01BatchFailure(
                    failure, cleanupConfirmed, failureStage, committedCount, committed.length);
        }
        return committedTexts;
    }

    public void testF01RuleExamplesAreConsistent() throws Exception {
        assertTrue(isConfiguredPlamoRouteDirection("en-ja"));
        assertTrue(isConfiguredPlamoRouteDirection("ja-en"));
        assertFalse(isConfiguredPlamoRouteDirection("en-gu"));
        assertFalse(isConfiguredPlamoRouteDirection("en-ml"));
        assertTrue(isRecoverableF01Failure(new F01BatchFailure(
                new F01TerminalInferenceFailure(), true, "native_terminal", 2, 8)));
        assertFalse(isRecoverableF01Failure(new F01BatchFailure(
                new F01TerminalInferenceFailure(), false, "native_terminal", 0, 8)));
        assertFalse(isRecoverableF01Failure(new F01BatchFailure(
                new AssertionError("invalid event"), true, "event_shape", 1, 8)));

        F01Vector vector = readF01Vector(getInstrumentation().getContext());
        JSONObject status = buildF01FailureStatus(Arrays.asList(
                f01FailureDiagnostic("en-gu", new F01BatchFailure(
                        new F01TerminalInferenceFailure(), true, "native_terminal", 2, 8)),
                f01FailureDiagnostic("en-ml", new F01BatchFailure(
                        new AssertionError("unexpected payload marker"), true,
                        "poll_deadline", 3, 8)),
                f01FailureDiagnostic("en-ja", new F01BatchFailure(
                        new AssertionError("event poll failed"), true, "event_poll", 0, 8)),
                f01FailureDiagnostic("ja-en", new F01BatchFailure(
                        new AssertionError(), false, "cleanup", 1, 8))));
        JSONArray diagnostics = status.getJSONArray("failures");
        assertEquals(3, status.getInt("schema_version"));
        assertEquals(4, diagnostics.length());
        assertEquals(6, diagnostics.getJSONObject(0).length());
        assertEquals("en-gu", diagnostics.getJSONObject(0).getString("direction_id"));
        assertEquals("native_terminal_failed",
                diagnostics.getJSONObject(0).getString("failure_category"));
        assertEquals("confirmed", diagnostics.getJSONObject(0).getString("cleanup_status"));
        assertEquals(2, diagnostics.getJSONObject(0).getInt("committed_segments"));
        assertEquals(8, diagnostics.getJSONObject(0).getInt("total_segments"));
        assertEquals("poll_deadline",
                diagnostics.getJSONObject(1).getString("failure_stage"));
        assertEquals("deadline_exceeded",
                diagnostics.getJSONObject(1).getString("failure_category"));
        assertEquals(3, diagnostics.getJSONObject(1).getInt("committed_segments"));
        assertEquals(8, diagnostics.getJSONObject(1).getInt("total_segments"));
        assertEquals("harness_or_protocol_failed",
                diagnostics.getJSONObject(2).getString("failure_category"));
        assertEquals("event_poll",
                diagnostics.getJSONObject(2).getString("failure_stage"));
        assertEquals("cleanup_unconfirmed",
                diagnostics.getJSONObject(3).getString("failure_category"));
        assertEquals("cleanup",
                diagnostics.getJSONObject(3).getString("failure_stage"));
        assertF01ReportContainsNoVectorText(vector, status.toString());
        assertFalse(status.toString().contains("unexpected payload marker"));
        assertEquals("f01-meaning-v3", vector.id);
        assertEquals(4, vector.directions.size());
        Map<String, String[]> completeOutputs = new HashMap<>();
        for (F01Direction direction : vector.directions) {
            assertEquals("none", direction.formRequest);
            assertEquals(8, direction.cases.size());
            String[] outputs = new String[direction.cases.size()];
            for (int i = 0; i < direction.cases.size(); i++) {
                F01Case testCase = direction.cases.get(i);
                for (String example : testCase.acceptedExamples) {
                    assertEquals(testCase.id, "preserved", classifyF01(testCase, example));
                }
                for (String example : testCase.reversedExamples) {
                    assertEquals(testCase.id, "reversed", classifyF01(testCase, example));
                }
                outputs[i] = testCase.acceptedExamples.get(0);
            }
            completeOutputs.put(direction.id, outputs);
        }
        JSONObject complete = buildF01Report(vector, completeOutputs, Collections.emptyList());
        assertEquals(4, complete.getInt("schema_version"));
        assertEquals(4, complete.getJSONArray("directions").length());
        assertEquals(0, complete.getJSONArray("unassessed_directions").length());
        JSONObject completeDirection = complete.getJSONArray("directions").getJSONObject(0);
        assertEquals("assessed", completeDirection.getString("assessment_status"));
        assertFalse(completeDirection.has("meaning_status"));
        assertF01ReportContainsNoVectorText(vector, complete.toString());

        F01Direction completed = vector.directions.get(0);
        Map<String, String[]> partialOutputs = new HashMap<>();
        partialOutputs.put(completed.id, completeOutputs.get(completed.id));
        List<F01UnassessedDirection> partialUnassessed = new ArrayList<>();
        for (int i = 1; i < vector.directions.size(); i++) {
            F01Direction direction = vector.directions.get(i);
            partialUnassessed.add(new F01UnassessedDirection(
                    direction.id, direction.sourceLanguage, direction.targetLanguage,
                    i == 1 ? "inference_failed" : "inference_not_attempted"));
        }
        JSONObject partial = buildF01Report(vector, partialOutputs, partialUnassessed);
        assertEquals(1, partial.getJSONArray("directions").length());
        JSONArray partialRows = partial.getJSONArray("unassessed_directions");
        assertEquals(3, partialRows.length());
        assertEquals("inference_failed", partialRows.getJSONObject(0).getString("reason_code"));
        assertEquals("inference_not_attempted", partialRows.getJSONObject(1).getString("reason_code"));
        assertEquals("inference_not_attempted", partialRows.getJSONObject(2).getString("reason_code"));
        assertEquals("not_assessed", partialRows.getJSONObject(0)
                .getString("assessment_status"));
        assertFalse(partialRows.getJSONObject(0).has("meaning_status"));

        List<F01UnassessedDirection> routeExcluded = new ArrayList<>();
        Map<String, String[]> routeOutputs = new HashMap<>();
        for (F01Direction direction : vector.directions) {
            if (isConfiguredPlamoRouteDirection(direction.id)) {
                routeOutputs.put(direction.id, completeOutputs.get(direction.id));
            } else {
                routeExcluded.add(new F01UnassessedDirection(
                        direction.id, direction.sourceLanguage, direction.targetLanguage,
                        "route_not_configured"));
            }
        }
        JSONObject routePolicy = buildF01Report(vector, routeOutputs, routeExcluded);
        assertEquals(2, routePolicy.getJSONArray("directions").length());
        JSONArray excludedRows = routePolicy.getJSONArray("unassessed_directions");
        assertEquals(2, excludedRows.length());
        assertEquals("route_not_configured",
                excludedRows.getJSONObject(0).getString("reason_code"));
        assertEquals("route_not_configured",
                excludedRows.getJSONObject(1).getString("reason_code"));

        String[] oneIncompleteOutput = completeOutputs.get(completed.id).clone();
        oneIncompleteOutput[0] = "";
        Map<String, String[]> incompleteOutputs = new HashMap<>();
        incompleteOutputs.put(completed.id, oneIncompleteOutput);
        JSONObject incomplete = buildF01Report(vector, incompleteOutputs, partialUnassessed);
        JSONObject incompleteDirection = incomplete.getJSONArray("directions").getJSONObject(0);
        assertEquals("assessed", incompleteDirection.getString("assessment_status"));
        assertEquals(7, incompleteDirection.getInt("preserved_count"));
        assertEquals(1, incompleteDirection.getInt("incomplete_count"));
        assertFalse(incompleteDirection.has("meaning_status"));
        assertF01ReportContainsNoVectorText(vector, partial.toString());
        assertF01ReportContainsNoVectorText(vector, incomplete.toString());

        Map<String, String[]> independentlyCompleted = new HashMap<>();
        independentlyCompleted.put("en-ja", completeOutputs.get("en-ja"));
        independentlyCompleted.put("en-gu", completeOutputs.get("en-gu"));
        List<F01UnassessedDirection> independentlyFailed = new ArrayList<>();
        independentlyFailed.add(new F01UnassessedDirection(
                "ja-en", "ja", "en", "inference_failed"));
        independentlyFailed.add(new F01UnassessedDirection(
                "en-ml", "en", "ml", "inference_failed"));
        JSONObject independent = buildF01Report(vector, independentlyCompleted,
                independentlyFailed);
        assertEquals(2, independent.getJSONArray("directions").length());
        assertEquals("en-ja", independent.getJSONArray("directions")
                .getJSONObject(0).getString("id"));
        assertEquals("en-gu", independent.getJSONArray("directions")
                .getJSONObject(1).getString("id"));
        assertEquals(2, independent.getJSONArray("unassessed_directions").length());
        assertF01ReportContainsNoVectorText(vector, independent.toString());
    }

    private void assertF01ReportContainsNoVectorText(F01Vector vector, String report) {
        for (F01Direction direction : vector.directions) {
            for (F01Case testCase : direction.cases) {
                assertFalse(testCase.id, report.contains(testCase.source));
                for (String example : testCase.acceptedExamples) {
                    assertFalse(testCase.id, report.contains(example));
                }
                for (String example : testCase.reversedExamples) {
                    assertFalse(testCase.id, report.contains(example));
                }
            }
        }
    }

    /** Consume the actual picker copy, after removal of the source directory. */
    public void testRealPlamoTranslatesOnEmulator() throws Throwable {
        Class<?> pluginClass =
                Class.forName("org.kotoha.app.LocalTranslationRuntimePlugin");
        android.content.Context context = getInstrumentation().getTargetContext();
        File staged = new File(context.getFilesDir(), "plamo");
        String manifestDigest = ModelPackageTest.digest(Files.readAllBytes(
                new File(staged, "model_manifest.json").toPath()));
        String termsDigest = new String(Files.readAllBytes(
                new File(staged, "terms-digest.txt").toPath()), StandardCharsets.UTF_8);
        String modelId = "plamo-3-translate-0.8b";
        try (ModelPackageStore.RuntimeWeightLease lease = new ModelPackageStore().openRuntimeWeight(
                context.getNoBackupFilesDir(), manifestDigest, modelId, termsDigest,
                ModelPackageStore.Provenance.USER_LOCAL, new ModelPackageTest.StoreOperation())) {
            assertEquals(PLAMO_MODEL_SIZE, lease.getWeightSize());
            assertEquals(PLAMO_MODEL_SHA256, lease.getWeightSha256());
            Object plugin = pluginClass.getDeclaredConstructor().newInstance();
            long runtime = 0;
            long engine = 0;
            try {
                Method load = method(pluginClass, "loadNativeRuntime");
                Method createRuntime = method(pluginClass, "nativeCreateRuntime",
                        int.class, long.class, long.class, long.class, long.class);
                Method destroyRuntime =
                        method(pluginClass, "nativeDestroyRuntime", long.class);
                Method createEngine = method(pluginClass, "nativeCreateEngine",
                        long.class, byte[].class);
                Method destroyEngine =
                        method(pluginClass, "nativeDestroyEngine", long.class);
                Method hasResidentModel =
                        method(pluginClass, "nativeHasResidentModel", long.class);
                load.invoke(plugin);
                // Four compute threads keep emulator prompt evaluation bounded.
                // This threshold is above the observed 570,517,504-byte model
                // buffer but below the 573,126,848-byte weight file, proving
                // retention follows backend allocation rather than file size.
                runtime = (Long) createRuntime.invoke(
                        plugin, 4, 0L, 1024L * 1024, 1024L * 1024, 572_000_000L);
                assertTrue(runtime != 0);
                byte[] descriptor = ("{\"adapter_id\":\"llama.cpp\","
                        + "\"required_capabilities\":[\"translation.text\"]}")
                        .getBytes(StandardCharsets.UTF_8);
                engine = (Long) createEngine.invoke(plugin, runtime, descriptor);
                assertTrue(engine != 0);
                assertEquals(Boolean.FALSE, hasResidentModel.invoke(plugin, engine));
                long[] lifetimeBefore = nativeResourceLifecycle(plugin, pluginClass);
                int successfulDirectionCount = 0;
                boolean previousDirectionSucceeded = false;
                long previousModelAcquisitions = lifetimeBefore[0];
                long previousModelReleases = lifetimeBefore[1];
                F01Vector f01Vector = readF01Vector(getInstrumentation().getContext());
                File f01Report = new File(context.getFilesDir(), "plamo-f01-results.json");
                File f01FailureStatus = new File(
                        context.getFilesDir(), "plamo-f01-failure-status.json");
                Files.deleteIfExists(f01Report.toPath());
                Files.deleteIfExists(f01FailureStatus.toPath());
                Map<String, String[]> f01Outputs = new HashMap<>();
                List<F01UnassessedDirection> runtimeUnassessed = new ArrayList<>();
                List<F01FailureDiagnostic> failureDiagnostics = new ArrayList<>();
                Throwable batchFailure = null;
                for (int directionIndex = 0;
                        directionIndex < f01Vector.directions.size(); directionIndex++) {
                    F01Direction direction = f01Vector.directions.get(directionIndex);
                    if (!isConfiguredPlamoRouteDirection(direction.id)) {
                        runtimeUnassessed.add(new F01UnassessedDirection(
                                direction.id, direction.sourceLanguage,
                                direction.targetLanguage, "route_not_configured"));
                        continue;
                    }
                    String[] sources = new String[direction.cases.size()];
                    String[] sourceLanguages = new String[direction.cases.size()];
                    String[] targetLanguages = new String[direction.cases.size()];
                    for (int i = 0; i < direction.cases.size(); i++) {
                        sources[i] = direction.cases.get(i).source;
                        sourceLanguages[i] = direction.sourceLanguage;
                        targetLanguages[i] = direction.targetLanguage;
                    }
                    try {
                        String[] directionOutputs = runPlamoBatch(
                                plugin, pluginClass, engine, lease, manifestDigest,
                                modelId, "job-plamo-f01-" + direction.id,
                                "run-plamo-f01-" + direction.id, sources,
                                sourceLanguages, targetLanguages, 480);
                        f01Outputs.put(direction.id, directionOutputs);
                        successfulDirectionCount++;
                        long[] afterDirection = nativeResourceLifecycle(plugin, pluginClass);
                        assertEquals(1, afterDirection[0] - afterDirection[1]);
                        assertEquals(afterDirection[2], afterDirection[3]);
                        assertEquals(Boolean.TRUE, hasResidentModel.invoke(plugin, engine));
                        if (previousDirectionSucceeded) {
                            assertEquals(previousModelAcquisitions, afterDirection[0]);
                            assertEquals(previousModelReleases, afterDirection[1]);
                        }
                        previousModelAcquisitions = afterDirection[0];
                        previousModelReleases = afterDirection[1];
                        previousDirectionSucceeded = true;
                    } catch (F01BatchFailure failure) {
                        previousDirectionSucceeded = false;
                        failureDiagnostics.add(f01FailureDiagnostic(direction.id, failure));
                        Throwable directionFailure = failure.getCause() == null
                                ? failure : failure.getCause();
                        // A failed configured route blocks inference evidence even when
                        // cleanup succeeds; non-route F01 directions were not attempted.
                        if (isConfiguredPlamoRouteDirection(direction.id) ||
                                !isRecoverableF01Failure(failure)) {
                            if (batchFailure == null) batchFailure = directionFailure;
                            else batchFailure.addSuppressed(directionFailure);
                        }
                        runtimeUnassessed.add(new F01UnassessedDirection(
                                direction.id, direction.sourceLanguage,
                                direction.targetLanguage, "inference_failed"));
                        if (!failure.cleanupConfirmed) {
                            for (int remaining = directionIndex + 1;
                                    remaining < f01Vector.directions.size(); remaining++) {
                                F01Direction notAttempted = f01Vector.directions.get(remaining);
                                runtimeUnassessed.add(new F01UnassessedDirection(
                                        notAttempted.id, notAttempted.sourceLanguage,
                                        notAttempted.targetLanguage, "inference_not_attempted"));
                            }
                            break;
                        }
                    } catch (Throwable failure) {
                        failureDiagnostics.add(new F01FailureDiagnostic(
                                direction.id, "harness_or_protocol_failed", "unknown", "harness",
                                0, direction.cases.size()));
                        if (batchFailure == null) batchFailure = failure;
                        else batchFailure.addSuppressed(failure);
                        runtimeUnassessed.add(new F01UnassessedDirection(
                                direction.id, direction.sourceLanguage,
                                direction.targetLanguage, "inference_failed"));
                        for (int remaining = directionIndex + 1;
                                remaining < f01Vector.directions.size(); remaining++) {
                            F01Direction notAttempted = f01Vector.directions.get(remaining);
                            runtimeUnassessed.add(new F01UnassessedDirection(
                                    notAttempted.id, notAttempted.sourceLanguage,
                                    notAttempted.targetLanguage, "inference_not_attempted"));
                        }
                        break;
                    }
                }
                JSONObject f01Summary = buildF01Report(
                        f01Vector, f01Outputs, runtimeUnassessed);
                Files.write(f01Report.toPath(),
                        f01Summary.toString().getBytes(StandardCharsets.UTF_8));
                if (!failureDiagnostics.isEmpty()) {
                    Files.write(f01FailureStatus.toPath(),
                            buildF01FailureStatus(failureDiagnostics).toString()
                                    .getBytes(StandardCharsets.UTF_8));
                }
                try {
                    assertEquals(0,
                            ((Integer) destroyEngine.invoke(plugin, engine)).intValue());
                    engine = 0;
                    long[] afterEngineDestroy = nativeResourceLifecycle(plugin, pluginClass);
                    assertEquals(afterEngineDestroy[0], afterEngineDestroy[1]);
                    assertEquals(afterEngineDestroy[2], afterEngineDestroy[3]);
                    assertTrue(successfulDirectionCount > 0);
                    assertEquals(0,
                            ((Integer) destroyRuntime.invoke(plugin, runtime)).intValue());
                    runtime = 0;
                } catch (Throwable teardownFailure) {
                    if (batchFailure != null) {
                        batchFailure.addSuppressed(teardownFailure);
                        throw batchFailure;
                    }
                    throw teardownFailure;
                }
                if (batchFailure != null) throw batchFailure;
            } finally {
                if (engine != 0) {
                    try {
                        method(pluginClass, "nativeDestroyEngine", long.class)
                                .invoke(plugin, engine);
                    } catch (Throwable ignored) {
                        // The primary failure is already propagating.
                    }
                }
                if (runtime != 0) {
                    try {
                        method(pluginClass, "nativeDestroyRuntime", long.class)
                                .invoke(plugin, runtime);
                    } catch (Throwable ignored) {
                        // The primary failure is already propagating.
                    }
                }
            }
        }
        assertOverBudgetTranslationReleasesPackageLease(
                context, manifestDigest, modelId, termsDigest);
    }

    private void assertOverBudgetTranslationReleasesPackageLease(
            android.content.Context context, String manifestDigest,
            String modelId, String termsDigest) throws Throwable {
        Class<?> pluginClass =
                Class.forName("org.kotoha.app.LocalTranslationRuntimePlugin");
        Object plugin = pluginClass.getDeclaredConstructor().newInstance();
        java.lang.reflect.Field appContext = pluginClass.getDeclaredField("appContext");
        appContext.setAccessible(true);
        appContext.set(plugin, context);

        Map<String, Object> request = new HashMap<>();
        request.put("jobId", 900001L);
        request.put("manifestDigest", manifestDigest);
        request.put("modelId", modelId);
        request.put("termsDigest", termsDigest);
        request.put("provenance", "user_local");
        // The measured model buffer exceeds this default 512 MiB threshold.
        request.put("modelRetentionBudgetBytes", 536870912L);
        Map<String, Object> generationBudget = new HashMap<>();
        generationBudget.put("max_prompt_tokens", 4096);
        // This short output only exercises package-lease teardown; the F01
        // batch above owns the larger generation budget and meaning assessment.
        generationBudget.put("minimum_output_tokens", 8);
        generationBudget.put("output_tokens_per_prompt_token", 1);
        request.put("generationBudget", generationBudget);
        Map<String, Object> segment = new HashMap<>();
        segment.put("promptUtf8", pfml3Prompt("en", "ja", "Hello")
                .getBytes(StandardCharsets.UTF_8));
        segment.put("sourceText", "Hello");
        segment.put("inputSnapshot", INPUT_SNAPSHOT);
        segment.put("sourceLanguage", "en");
        segment.put("targetLanguage", "ja");
        request.put("segments", Collections.singletonList(segment));
        request.put("stopStrings", Arrays.asList("<|plamo:tag|>", "<|plamo:bos|>"));

        CountDownLatch translationCompleted = new CountDownLatch(1);
        AtomicReference<Object> translationOutput = new AtomicReference<>();
        AtomicReference<String> translationError = new AtomicReference<>();
        ((MethodChannel.MethodCallHandler) plugin).onMethodCall(
                new MethodCall("translate", request), new MethodChannel.Result() {
                    @Override
                    public void success(Object value) {
                        translationOutput.set(value);
                        translationCompleted.countDown();
                    }

                    @Override
                    public void error(String code, String message, Object details) {
                        translationError.set(code);
                        translationCompleted.countDown();
                    }

                    @Override
                    public void notImplemented() {
                        translationError.set("not_implemented");
                        translationCompleted.countDown();
                    }
                });
        assertTrue("over-budget PLaMo translation did not complete",
                translationCompleted.await(5, TimeUnit.MINUTES));
        assertNull("over-budget translation failed: " + translationError.get(),
                translationError.get());
        assertTrue(translationOutput.get() instanceof List);
        List<?> outputs = (List<?>) translationOutput.get();
        assertEquals(1, outputs.size());
        assertTrue(outputs.get(0) instanceof byte[]);
        assertFalse(new String((byte[]) outputs.get(0), StandardCharsets.UTF_8)
                .trim().isEmpty());

        ModelPackageStore store = new ModelPackageStore();
        byte[] terms = readStoredTermsAfterRuntimeRelease(
                store, context.getNoBackupFilesDir(), manifestDigest);
        assertTrue(terms.length > 0);
    }

    private static byte[] readStoredTermsAfterRuntimeRelease(
            ModelPackageStore store, File baseDir, String manifestDigest) throws Throwable {
        for (Method candidate : ModelPackageStore.class.getDeclaredMethods()) {
            Class<?>[] parameters = candidate.getParameterTypes();
            if (!candidate.getName().startsWith("readStoredFile") ||
                    candidate.getReturnType() != byte[].class || parameters.length != 5 ||
                    parameters[0] != File.class || parameters[1] != String.class ||
                    parameters[2] != String.class || parameters[3] != int.class) continue;
            candidate.setAccessible(true);
            try {
                return (byte[]) candidate.invoke(
                        store, baseDir, manifestDigest, "license/terms.txt", 4096,
                        new ModelPackageTest.StoreOperation());
            } catch (InvocationTargetException failure) {
                throw failure.getCause();
            }
        }
        throw new NoSuchMethodException("ModelPackageStore.readStoredFile");
    }

    /** Keep the test-only native buffer probe independent of real-model translation. */
    public void testNativePlamoResourceMemoryProbe() throws Throwable {
        Class<?> pluginClass =
                Class.forName("org.kotoha.app.LocalTranslationRuntimePlugin");
        android.content.Context context = getInstrumentation().getTargetContext();
        File report = new File(context.getFilesDir(), "plamo-resource-probe.json");
        File status = new File(context.getFilesDir(), "plamo-resource-probe-status.json");
        Files.deleteIfExists(report.toPath());
        Files.deleteIfExists(status.toPath());
        writeResourceProbeStatus(status, "not_reached", null, null);

        File staged = new File(context.getFilesDir(), "plamo");
        String manifestDigest = ModelPackageTest.digest(Files.readAllBytes(
                new File(staged, "model_manifest.json").toPath()));
        String termsDigest = new String(Files.readAllBytes(
                new File(staged, "terms-digest.txt").toPath()), StandardCharsets.UTF_8);
        try (ModelPackageStore.RuntimeWeightLease lease = new ModelPackageStore().openRuntimeWeight(
                context.getNoBackupFilesDir(), manifestDigest, "plamo-3-translate-0.8b",
                termsDigest, ModelPackageStore.Provenance.USER_LOCAL,
                new ModelPackageTest.StoreOperation())) {
            assertEquals(PLAMO_MODEL_SIZE, lease.getWeightSize());
            assertEquals(PLAMO_MODEL_SHA256, lease.getWeightSha256());
            Object plugin = pluginClass.getDeclaredConstructor().newInstance();
            method(pluginClass, "loadNativeRuntime").invoke(plugin);
            String phase = "actual_allocation";
            try {
                Method resourceProbe = method(pluginClass, "nativeResourceMemoryProbePass",
                        int.class, int.class, int.class, boolean.class);
                writeResourceProbeStatus(status, "started", phase, null);
                String actualJson = (String) resourceProbe.invoke(
                        plugin, lease.getDescriptor().getFd(), 512, 128, false);
                assertNotNull("actual resource pass returned no measurement", actualJson);
                JSONObject actualPass = new JSONObject(actualJson);

                phase = "no_alloc_estimate";
                writeResourceProbeStatus(status, "started", phase, null);
                String estimateJson = (String) resourceProbe.invoke(
                        plugin, lease.getDescriptor().getFd(), 512, 128, true);
                assertNotNull(
                        "no-allocation resource pass returned no measurement", estimateJson);
                JSONObject estimatePass = new JSONObject(estimateJson);
                assertFalse(actualPass.getBoolean("no_alloc"));
                assertTrue(estimatePass.getBoolean("no_alloc"));

                JSONObject actualRss = actualPass.getJSONObject("rss_bytes");
                JSONObject estimateRss = estimatePass.getJSONObject("rss_bytes");
                JSONObject probe = new JSONObject();
                probe.put("schema_version", 1);
                probe.put("context_tokens", 512);
                probe.put("batch_tokens", 128);
                probe.put("actual", new JSONObject()
                        .put("no_alloc", false)
                        .put("buffers", actualPass.getJSONArray("buffers"))
                        .put("totals", actualPass.getJSONObject("totals")));
                probe.put("no_alloc_estimate", new JSONObject()
                        .put("no_alloc", true)
                        .put("buffers", estimatePass.getJSONArray("buffers"))
                        .put("totals", estimatePass.getJSONObject("totals")));
                probe.put("rss_bytes", new JSONObject()
                        .put("actual_before", actualRss.getLong("before"))
                        .put("actual_with_context", actualRss.getLong("with_context"))
                        .put("actual_after_teardown", actualRss.getLong("after_teardown"))
                        .put("estimate_before", estimateRss.getLong("before"))
                        .put("estimate_with_context", estimateRss.getLong("with_context"))
                        .put("estimate_after_teardown", estimateRss.getLong("after_teardown")));
                String probeJson = probe.toString();
                assertTrue(probe.getJSONObject("actual").getJSONArray("buffers").length() > 0);
                assertTrue(probe.getJSONObject("no_alloc_estimate")
                        .getJSONArray("buffers").length() > 0);
                Files.write(report.toPath(), probeJson.getBytes(StandardCharsets.UTF_8));
                writeResourceProbeStatus(status, "ok", null, null);
            } catch (Throwable failure) {
                writeResourceProbeStatus(
                        status, "failed", phase, resourceProbeFailureCode(failure));
                throw failure;
            }
        }
    }

}
