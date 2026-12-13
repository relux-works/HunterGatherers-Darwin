package org.tundraclans.game;

import static org.junit.Assert.*;

import android.Manifest;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Process;
import android.os.SystemClock;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.WebView;

import androidx.test.core.app.ActivityScenario;
import androidx.test.ext.junit.runners.AndroidJUnit4;
import androidx.test.platform.app.InstrumentationRegistry;

import org.json.JSONObject;
import org.json.JSONTokener;
import org.junit.Test;
import org.junit.runner.RunWith;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;

@RunWith(AndroidJUnit4.class)
public final class PackagedGameTest {
    private static final String APP = "org.tundraclans.game.smoke";
    private static final String ORIGIN = "https://appassets.androidplatform.net";
    private static final String PAGE = ORIGIN + "/assets/index.html";
    private static final String HOME_STATE = "(function(){"
            + "if(self===top && location.href==='about:blank' && document.URL==='about:blank')return 'pending';"
            + "if(self!==top || location.origin!==" + JSONObject.quote(ORIGIN)
            + " || location.href!==" + JSONObject.quote(PAGE)
            + " || document.URL!==" + JSONObject.quote(PAGE) + ")return 'wrong-page';"
            + "var runtime=document.documentElement.getAttribute('data-runtime');"
            + "if(runtime==='unavailable')return 'unavailable';"
            + "var start=document.querySelector('[data-do=setup]');"
            + "return document.readyState==='complete' && runtime==='ready' && start && !start.disabled"
            + " && start.getClientRects().length>0 ? 'ready':'pending';})()";
    private static final String SAVE = "localStorage.getItem('tundra.local.v1')";
    private static final String FIRST_PLAYER = "Tundra smoke first";
    private static final String SECOND_PLAYER = "Tundra smoke second";

    /**
     * Drives the real bundled interface while the Android sandbox denies Internet access.
     * The second instrumentation process checks a record written by the first process.
     */
    @Test public void offlineTurnAndRestore() throws Exception {
        Context target = InstrumentationRegistry.getInstrumentation().getTargetContext();
        assertEquals("This test may only run in the smoke sandbox", APP, target.getPackageName());
        assertEquals("The cold launch must work without Internet permission", PackageManager.PERMISSION_DENIED,
                target.checkSelfPermission(Manifest.permission.INTERNET));
        SharedPreferences witness = target.getSharedPreferences("instrumented-turn", Context.MODE_PRIVATE);
        String phase = InstrumentationRegistry.getArguments().getString("phase", "turn");
        assertEquals("The optional archive runner must target the real WebView host", APP + ":archive",
                processName(target));
        try (ActivityScenario<LegacyActivity> activity = ActivityScenario.launch(ArchiveVisit.intent(target))) {
            waitForGameHome(activity);
            assertEquals(ORIGIN, stringValue(evaluate(activity, "location.origin")));
            assertEquals("/assets/index.html", stringValue(evaluate(activity, "location.pathname")));
            if ("restore".equals(phase)) {
                String record = witness.getString("record", null);
                assertNotNull("Run the turn phase first", record);
                assertNotEquals("The restore phase must start in a different process", Process.myPid(),
                        witness.getInt("pid", -1));
                verifyResume(activity, record, witness.getString("nextPlayer", ""));
                return;
            }
            assertEquals("turn", phase);
            click(activity, "[data-do=setup]");
            waitFor(activity, "!!document.querySelector('#setup-form [name=p1]')", "local player setup");
            setName(activity, "p0", FIRST_PLAYER);
            setName(activity, "p1", SECOND_PLAYER);
            click(activity, "#setup-form button[type=submit]");
            waitFor(activity, "!!document.querySelector('#turn-panel, [data-do=replace-local]')", "first turn");
            if ("true".equals(evaluate(activity, "!!document.querySelector('[data-do=replace-local]')"))) {
                click(activity, "[data-do=replace-local]");
            }
            waitFor(activity, "!!document.querySelector('#turn-panel [data-do=step]')", "legal placement selector");
            click(activity, "#turn-panel [data-do=step]");
            for (int angle = 0; angle < 4 && !"true".equals(evaluate(activity,
                    "!!document.querySelector('.tile-tools [data-do=confirm]:enabled')")); angle++) {
                click(activity, ".tile-tools [data-do=rotate]");
            }
            click(activity, ".tile-tools [data-do=confirm]");
            click(activity, "#turn-panel [data-action=pass]");
            click(activity, ".tile-tools [data-do=confirm]");
            waitFor(activity, "JSON.parse(" + SAVE + ")?.moves?.length === 2", "durable complete turn");
            String record = stringValue(evaluate(activity, SAVE));
            JSONObject data = new JSONObject(record);
            assertEquals("place", data.getJSONArray("moves").getJSONObject(0).getString("type"));
            assertEquals("action", data.getJSONArray("moves").getJSONObject(1).getString("type"));
            assertEquals("pass", data.getJSONArray("moves").getJSONObject(1).getString("id"));
            waitFor(activity, "!!document.querySelector('#turn-panel [data-do=step]')", "next placement turn");
            String nextPlayer = stringValue(evaluate(activity, "document.querySelector('#turn-panel .turn-label').textContent.trim()"));
            // Completing a forest with a menhir may grant an extra turn to the first player.
            assertTrue(FIRST_PLAYER.equals(nextPlayer) || SECOND_PLAYER.equals(nextPlayer));
            assertTrue(witness.edit().putString("record", record).putString("nextPlayer", nextPlayer)
                    .putInt("pid", Process.myPid()).commit());
            activity.recreate();
            waitForGameHome(activity);
            verifyResume(activity, record, nextPlayer);
        }
    }

    private static String processName(Context target) {
        android.app.ActivityManager manager = target.getSystemService(android.app.ActivityManager.class);
        for (android.app.ActivityManager.RunningAppProcessInfo entry : manager.getRunningAppProcesses()) {
            if (entry.pid == Process.myPid()) return entry.processName;
        }
        throw new AssertionError("Current instrumentation process not found");
    }

    // Checks the optional runner independently of WebView availability on the device.
    @Test public void archiveRunnerHasRealProcessAndSandbox() throws Exception {
        Context target = InstrumentationRegistry.getInstrumentation().getTargetContext();
        android.content.pm.ActivityInfo info = target.getPackageManager().getActivityInfo(
                new android.content.ComponentName(target, LegacyActivity.class), 0);
        assertEquals(APP, target.getPackageName());
        assertEquals(APP + ":archive", processName(target));
        assertEquals(info.processName, processName(target));
        assertFalse(info.exported);
        assertEquals(target.getApplicationInfo().dataDir, info.applicationInfo.dataDir);
    }

    // On a functioning WebView, the ordinary return button must produce the
    // neutral, user-directed result instead of a provider-failure prompt.
    @Test public void normalArchiveReturnIsNeutral() throws Exception {
        Context target = InstrumentationRegistry.getInstrumentation().getTargetContext();
        assertEquals(APP + ":archive", processName(target));
        try (ActivityScenario<LegacyActivity> activity = ActivityScenario.launchActivityForResult(ArchiveVisit.intent(target))) {
            waitFor(activity, "document.readyState === 'complete' && typeof window.tundraBack === 'function'",
                    "healthy compatibility table");
            activity.onActivity(a -> {
                java.util.ArrayList<android.view.View> matches = new java.util.ArrayList<>();
                a.getWindow().getDecorView().findViewsWithText(matches, a.getString(R.string.archive_back),
                        android.view.View.FIND_VIEWS_WITH_TEXT);
                assertEquals(1, matches.size());
                assertTrue(matches.get(0).performClick());
            });
            assertEquals(LegacyActivity.RETURNED, activity.getResult().getResultCode());
        }
    }

    private static void setName(ActivityScenario<LegacyActivity> activity, String fieldName, String name)
            throws Exception {
        evaluate(activity, "(() => {const e=document.querySelector("
                + JSONObject.quote("#setup-form [name=" + fieldName + "]") + ");"
                + "e.value=" + JSONObject.quote(name) + ";e.dispatchEvent(new Event('input',{bubbles:true}));})()");
    }

    private static void verifyResume(ActivityScenario<LegacyActivity> activity, String record, String expectedPlayer)
            throws Exception {
        click(activity, "[data-do=resume]");
        waitFor(activity, "!!document.querySelector('#turn-panel [data-do=step]')"
                        + " && document.querySelector('#turn-panel .turn-label').textContent.trim() === "
                        + JSONObject.quote(expectedPlayer), "restored player's placement turn");
        assertEquals("Resuming must preserve the exact committed game record", record,
                stringValue(evaluate(activity, SAVE)));
    }

    private static void click(ActivityScenario<LegacyActivity> activity, String selector) throws Exception {
        String visible = "Array.from(document.querySelectorAll(" + JSONObject.quote(selector)
                + ")).find(e => e.getClientRects().length > 0 && !e.disabled)";
        waitFor(activity, "!!(" + visible + ")", "enabled control " + selector);
        assertEquals("true", evaluate(activity, "(() => {const e=" + visible
                + ";if (!e) return false;e.click();return true;})()"));
    }

    private static void waitFor(ActivityScenario<LegacyActivity> activity, String condition, String claim)
            throws Exception {
        long deadline = SystemClock.elapsedRealtime() + 40_000;
        do {
            if ("true".equals(evaluate(activity, "Boolean(" + condition + ")"))) return;
            SystemClock.sleep(120);
        } while (SystemClock.elapsedRealtime() < deadline);
        fail("Could not observe " + claim + " in the packaged WebView");
    }

    private static String stringValue(String json) throws Exception {
        Object value = new JSONTokener(json).nextValue();
        assertTrue("Expected a persisted string", value instanceof String);
        return (String) value;
    }

    // The static HTML can show Start before the module installs its click handler.
    // Exercise the real enabled control as soon as the wired home is available;
    // do not wait for catalogs, a turn, or the result of clicking it.
    private static void waitForGameHome(ActivityScenario<LegacyActivity> activity) throws Exception {
        long deadline = SystemClock.elapsedRealtime() + 40_000;
        do {
            long left = Math.max(1, deadline - SystemClock.elapsedRealtime());
            String state = evaluate(activity, HOME_STATE, true, Math.min(8_000, left));
            if ("\"ready\"".equals(state)) return;
            assertFalse("The packaged game reported an unavailable runtime", "\"unavailable\"".equals(state));
            assertTrue("Unexpected archive document during startup", state == null || "\"pending\"".equals(state));
            SystemClock.sleep(120);
        } while (SystemClock.elapsedRealtime() < deadline);
        fail("Could not observe the wired, enabled Start action in the packaged WebView");
    }

    private static String evaluate(ActivityScenario<LegacyActivity> activity, String script) throws Exception {
        return evaluate(activity, script, false, 8_000);
    }

    private static String evaluate(ActivityScenario<LegacyActivity> activity, String script,
                                   boolean starting, long timeoutMs) throws Exception {
        CountDownLatch returned = new CountDownLatch(1);
        AtomicReference<String> result = new AtomicReference<>();
        activity.onActivity(a -> {
            WebView web = findWebView(a.findViewById(android.R.id.content));
            if (web == null) { returned.countDown(); return; }
            if (starting) {
                String url = web.getUrl();
                if (!web.isAttachedToWindow() || url == null || url.isEmpty() || "about:blank".equals(url)) {
                    returned.countDown();
                    return;
                }
                assertTrue("Unexpected native archive URL", PAGE.equals(url));
                if (web.getProgress() != 100) { returned.countDown(); return; }
            }
            web.evaluateJavascript(script, output -> { result.set(output); returned.countDown(); });
        });
        assertTrue("WebView did not return a DOM observation", returned.await(timeoutMs, TimeUnit.MILLISECONDS));
        return result.get();
    }

    private static WebView findWebView(View root) {
        if (root instanceof WebView) return (WebView) root;
        if (root instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) root;
            for (int i = 0; i < group.getChildCount(); i++) {
                WebView found = findWebView(group.getChildAt(i));
                if (found != null) return found;
            }
        }
        return null;
    }
}
