package org.kotoha.app;

import android.test.InstrumentationTestCase;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.nio.file.Files;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;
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
    private static final String PLAMO_ENGLISH_TERMS_SHA256 =
            "0a91796807d0f1641a0543f2ace9a973190d3acd71a6336251988af410d6c2f7";
    private static final String PLAMO_JAPANESE_TERMS_SHA256 =
            "835e967f5a744c4a337e474f9f23a4cb879a6ac442fcc3e3a557df07d561c68a";
    private static final String HELLO_WORLD_JA =
            "\u3053\u3093\u306b\u3061\u306f\u3001\u4e16\u754c\u3002";

    private interface NativeCall {
        Object run() throws Throwable;
    }

    private static Method method(Class<?> type, String name, Class<?>... parameters)
            throws Exception {
        Method result = type.getDeclaredMethod(name, parameters);
        result.setAccessible(true);
        return result;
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

    private static List<Map<String, String>> expectedSegment(
            String sourceText, String inputSnapshot, String sourceLanguage,
            String targetLanguage, String resultRef) {
        Map<String, String> segment = new HashMap<>();
        segment.put("segment_id", "segment-1");
        segment.put("source_text", sourceText);
        segment.put("input_snapshot", inputSnapshot);
        segment.put("source_language", sourceLanguage);
        segment.put("target_language", targetLanguage);
        segment.put("result_ref", resultRef);
        return Collections.singletonList(segment);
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
        List<Map<String, String>> expected = expectedSegment(
                text, INPUT_SNAPSHOT, "de", "ar", "translation-1");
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

    private static void assertEmbeddedNulRejected(
            Class<?> pluginClass, Object plugin, long engine,
            ModelPackageTest fixtureOwner, boolean inKey,
            String jobId, String runId) throws Throwable {
        byte[] bytes = nulGgufFixture(inKey);
        try (ModelPackageTest.StorageFixture f =
                fixtureOwner.new StorageFixture(bytes)) {
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "storePackage", f.args));
            String digest = (String) f.args.get("manifestDigest");
            ModelPackageStore store = new ModelPackageStore();
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, digest, ModelPackageTest.MODEL_ID,
                    (String) f.args.get("termsDigest"),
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
                assertEquals("embedded_nul_rejected",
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
        Class<?> pluginClass = Class.forName("org.kotoha.app.EvidenceModelRuntimePlugin");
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
                    (String) f.args.get("termsDigest"), new ModelPackageTest.StoreOperation());
            try {
                Object plugin = pluginClass.getDeclaredConstructor().newInstance();
                Method load = method(pluginClass, "loadNativeRuntime");
                Method createRuntime = method(pluginClass, "nativeCreateRuntime",
                        int.class, long.class, long.class, long.class);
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
                        runtimePlugin, 1, 1L, 1024L * 1024, 1024L * 1024));
                long runtime = (Long) createRuntime.invoke(
                        plugin, 1, 0L, 1024L * 1024, 1024L * 1024);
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

                assertEmbeddedNulRejected(
                        pluginClass, plugin, engine, fixtureOwner, true,
                        "job-504", "run-504");
                assertEmbeddedNulRejected(
                        pluginClass, plugin, engine, fixtureOwner, false,
                        "job-505", "run-505");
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

    private static void assertPlamoBatchTranslation(
            Object plugin, Class<?> pluginClass, long engine,
            ModelPackageStore.RuntimeWeightLease lease, String manifestDigest,
            String modelId, String jobId, String runId, String[] sourceTexts,
            String[] sourceLanguages, String[] targetLanguages, String[] expected)
            throws Throwable {
        Method begin = method(pluginClass, "nativeBegin",
                String.class, int.class, String.class, String.class,
                String.class, long.class, String.class);
        Method end = method(pluginClass, "nativeEnd", String.class, String.class);
        Method submit = method(pluginClass, "nativeSubmit", long.class, byte[].class);
        Method poll = method(pluginClass, "nativePollEvent",
                long.class, int.class, int.class);
        Method destroyJob = method(pluginClass, "nativeDestroyJob", long.class);
        String reference = (String) begin.invoke(
                plugin, jobId, lease.getDescriptor().getFd(), manifestDigest,
                modelId, lease.getTermsDigest(),
                lease.getWeightSize(), lease.getWeightSha256());
        assertNotNull(reference);
        long job = (Long) submit.invoke(plugin, engine, plamoBatchRequest(
                jobId, runId, reference, sourceTexts, sourceLanguages,
                targetLanguages));
        assertTrue(job != 0);
        String[] committedTexts = new String[sourceTexts.length];
        boolean[] committed = new boolean[sourceTexts.length];
        boolean terminal = false;
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(480);
        while (!terminal) {
            Object result = poll.invoke(plugin, job, 1000, 1024 * 1024);
            if (result == null) {
                assertTrue("PLaMo batch job did not finish within its deadline",
                        System.nanoTime() < deadline);
                continue;
            }
            JSONObject event = new JSONObject(
                    new String((byte[]) result, StandardCharsets.UTF_8));
            assertEquals(jobId, event.getString("job_id"));
            String kind = event.getString("kind");
            if ("segment.committed".equals(kind)) {
                JSONObject payload = event.getJSONObject("payload");
                String segmentId = payload.getString("segment_id");
                int index = Integer.parseInt(segmentId.substring("segment-".length())) - 1;
                assertEquals("segment-" + (index + 1), segmentId);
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
                JSONObject payload = event.getJSONObject("payload");
                assertEquals("succeeded", payload.getString("outcome"));
                JSONArray refs = payload.getJSONArray("result_refs");
                assertEquals(sourceTexts.length, refs.length());
                assertEquals("translation-1", refs.getString(0));
                assertEquals("translation-2", refs.getString(1));
                terminal = true;
            } else {
                fail("unexpected PLaMo job event kind");
            }
        }
        for (int i = 0; i < expected.length; i++) {
            assertTrue("missing committed segment " + (i + 1), committed[i]);
            assertFalse("PLaMo output kept a control token",
                    committedTexts[i].contains("<|plamo:"));
            assertEquals(expected[i], committedTexts[i].trim());
        }
        assertEquals(0, destroyJobWhenReady(plugin, destroyJob, job));
        assertEquals(Boolean.FALSE, end.invoke(plugin, jobId, reference));
    }

    private static Map<?, ?> findStoredPackage(
            ModelPackageTest fixtureOwner, ModelPackagePlugin plugin, String manifestDigest)
            throws Throwable {
        String after = null;
        while (true) {
            Map<String, Object> request = null;
            if (after != null) {
                request = new HashMap<>();
                request.put("afterManifestDigest", after);
            }
            Map<?, ?> page = (Map<?, ?>)
                    fixtureOwner.succeeded(plugin, "listStored", request);
            List<?> items = (List<?>) page.get("items");
            for (Object item : items) {
                assertTrue(item instanceof Map);
                Map<?, ?> row = (Map<?, ?>) item;
                if (manifestDigest.equals(row.get("manifestDigest"))) return row;
            }
            if (!Boolean.TRUE.equals(page.get("hasMore"))) return null;
            assertFalse(items.isEmpty());
            Map<?, ?> last = (Map<?, ?>) items.get(items.size() - 1);
            after = (String) last.get("manifestDigest");
        }
    }

    /**
     * Reads the ephemeral, exact fixture set and stores it through the same
     * selected-provider/native integrity path used by inference evidence.
     */
    private ModelPackageTest.StorageFixture storeRealPlamoPackage(
            ModelPackageTest fixtureOwner) throws Throwable {
        File staged = new File(
                getInstrumentation().getTargetContext().getFilesDir(), "plamo");
        File model = new File(staged, "model.gguf");
        File englishTermsFile = new File(staged, "LICENSE/en");
        File japaneseTermsFile = new File(staged, "LICENSE/ja");
        File localManifestFile = new File(staged, "model_manifest.json");
        File localTermsDigestFile = new File(staged, "terms-digest.txt");
        assertTrue("staged PLaMo model is missing", model.isFile());
        assertTrue("staged English license is missing", englishTermsFile.isFile());
        assertTrue("staged Japanese license is missing", japaneseTermsFile.isFile());
        assertTrue("staged user-local manifest is missing", localManifestFile.isFile());
        assertTrue("staged user-local terms digest is missing", localTermsDigestFile.isFile());
        assertEquals(PLAMO_MODEL_SIZE, model.length());
        assertEquals(PLAMO_MODEL_SHA256, ModelPackageTest.digest(model));
        byte[] englishTerms = Files.readAllBytes(englishTermsFile.toPath());
        byte[] japaneseTerms = Files.readAllBytes(japaneseTermsFile.toPath());
        assertEquals(PLAMO_ENGLISH_TERMS_SHA256, ModelPackageTest.digest(englishTerms));
        assertEquals(PLAMO_JAPANESE_TERMS_SHA256, ModelPackageTest.digest(japaneseTerms));
        byte[] localManifest = Files.readAllBytes(localManifestFile.toPath());
        String localTermsDigest = new String(
                Files.readAllBytes(localTermsDigestFile.toPath()), StandardCharsets.UTF_8);
        Map<String, byte[]> localTermsFiles = new HashMap<>();
        localTermsFiles.put("LICENSE/en", englishTerms);
        localTermsFiles.put("LICENSE/ja", japaneseTerms);

        ModelPackageTest.StorageFixture f = fixtureOwner.new StorageFixture(
                model, localManifest, localTermsDigest, localTermsFiles, true);
        boolean storedSuccessfully = false;
        try {
            assertFalse("user-local package must not claim a publisher signature",
                    f.args.containsKey("signatureSha256"));
            String manifestDigest = (String) f.args.get("manifestDigest");
            assertNull("the test package must not replace a stored user package",
                    findStoredPackage(fixtureOwner, f.plugin, manifestDigest));
            assertEquals(Boolean.TRUE,
                    fixtureOwner.succeeded(f.plugin, "storePackage", f.args));
            Map<?, ?> stored = findStoredPackage(fixtureOwner, f.plugin, manifestDigest);
            assertNotNull("native store did not retain the local package", stored);
            assertEquals("user_local", stored.get("provenance"));
            assertNull(stored.get("signatureSha256"));
            assertEquals("plamo-3-translate-0.8b", stored.get("modelId"));
            storedSuccessfully = true;
            return f;
        } finally {
            if (!storedSuccessfully) f.close();
        }
    }

    /**
     * Real inference is separate from the import-only evidence case. The
     * store helper above verifies and copies the exact same user-local package.
     */
    public void testRealPlamoTranslatesOnEmulator() throws Throwable {
        Class<?> pluginClass =
                Class.forName("org.kotoha.app.EvidenceModelRuntimePlugin");
        ModelPackageTest fixtureOwner = new ModelPackageTest();
        fixtureOwner.injectInstrumentation(getInstrumentation());
        try (ModelPackageTest.StorageFixture f = storeRealPlamoPackage(fixtureOwner)) {
            String manifestDigest = (String) f.args.get("manifestDigest");
            ModelPackageStore store = new ModelPackageStore();
            ModelPackageStore.RuntimeWeightLease lease = store.openRuntimeWeight(
                    f.privateRoot, manifestDigest, (String) f.args.get("modelId"),
                    (String) f.args.get("termsDigest"),
                    ModelPackageStore.Provenance.USER_LOCAL,
                    new ModelPackageTest.StoreOperation());
            Object plugin = pluginClass.getDeclaredConstructor().newInstance();
            long runtime = 0;
            long engine = 0;
            try {
                Method load = method(pluginClass, "loadNativeRuntime");
                Method createRuntime = method(pluginClass, "nativeCreateRuntime",
                        int.class, long.class, long.class, long.class);
                Method destroyRuntime =
                        method(pluginClass, "nativeDestroyRuntime", long.class);
                Method createEngine = method(pluginClass, "nativeCreateEngine",
                        long.class, byte[].class);
                Method destroyEngine =
                        method(pluginClass, "nativeDestroyEngine", long.class);
                load.invoke(plugin);
                // Four compute threads keep emulator prompt evaluation bounded.
                runtime = (Long) createRuntime.invoke(
                        plugin, 4, 0L, 1024L * 1024, 1024L * 1024);
                assertTrue(runtime != 0);
                byte[] descriptor = ("{\"adapter_id\":\"llama.cpp\","
                        + "\"required_capabilities\":[\"translation.text\"]}")
                        .getBytes(StandardCharsets.UTF_8);
                engine = (Long) createEngine.invoke(plugin, runtime, descriptor);
                assertTrue(engine != 0);
                assertPlamoBatchTranslation(
                        plugin, pluginClass, engine, lease, manifestDigest,
                        (String) f.args.get("modelId"),
                        "job-plamo-batch", "run-plamo-batch",
                        new String[] {"Hello, world.", HELLO_WORLD_JA},
                        new String[] {"en", "ja"}, new String[] {"ja", "en"},
                        new String[] {HELLO_WORLD_JA, "Hello, world."});
                assertEquals(0,
                        ((Integer) destroyEngine.invoke(plugin, engine)).intValue());
                engine = 0;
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
                lease.close();
            }
        }
    }
}
