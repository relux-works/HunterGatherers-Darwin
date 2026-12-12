package org.tundraclans.game;

import android.annotation.SuppressLint;
import android.annotation.TargetApi;
import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Insets;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.view.WindowInsets;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;

import androidx.webkit.WebViewAssetLoader;

import java.io.ByteArrayInputStream;
import java.util.Collections;

/** Serves the packaged game at a secure origin, including its initial offline launch. */
public final class LegacyActivity extends Activity {
    private static final String HOST = WebViewAssetLoader.DEFAULT_DOMAIN;
    private static final String START = "https://" + HOST + "/assets/index.html";
    private static final int BACKGROUND = Color.rgb(18, 45, 50);
    static final int RETURNED = RESULT_FIRST_USER;
    static final int PROVIDER_UNAVAILABLE = RESULT_FIRST_USER + 1;
    private WebViewAssetLoader assets;
    private FrameLayout screen;
    private WebView game;

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        if (!ArchiveVisit.claim(getIntent())) {
            providerUnavailable();
            return;
        }
        LinearLayout shell = new LinearLayout(this);
        shell.setOrientation(LinearLayout.VERTICAL);
        shell.setBackgroundColor(BACKGROUND);
        screen = new FrameLayout(this);
        screen.setBackgroundColor(BACKGROUND);
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            shell.setOnApplyWindowInsetsListener((view, insets) -> {
                Insets safe = insets.getInsets(WindowInsets.Type.systemBars()
                        | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
                view.setPadding(safe.left, safe.top, safe.right, safe.bottom);
                return insets;
            });
        }
        LinearLayout actions = new LinearLayout(this);
        Button back = new Button(this);
        back.setText(R.string.archive_back);
        back.setOnClickListener(v -> returnToGame());
        Button transfer = new Button(this);
        transfer.setText(R.string.archive_import);
        transfer.setOnClickListener(v -> importLocal());
        actions.addView(back, new LinearLayout.LayoutParams(0,-2,1));
        actions.addView(transfer, new LinearLayout.LayoutParams(0,-2,2));
        shell.addView(actions);
        shell.addView(screen, new LinearLayout.LayoutParams(-1,0,1));
        setContentView(shell);
        assets = new WebViewAssetLoader.Builder()
                .addPathHandler("/assets/", new WebViewAssetLoader.AssetsPathHandler(this))
                .build();
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::onGameBack);
        }
        openGame();
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void openGame() {
        if (isFinishing() || isDestroyed() || game != null) return;
        screen.removeAllViews();
        try {
            game = new WebView(this);
            game.setBackgroundColor(BACKGROUND);
            WebSettings settings = game.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
            settings.setSupportMultipleWindows(false);
            game.setWebChromeClient(new WebChromeClient());
            game.setWebViewClient(Build.VERSION.SDK_INT >= 26 ? new RecoverableClient() : new LocalClient());
            screen.addView(game, new FrameLayout.LayoutParams(-1, -1));
            game.loadUrl(START);
        } catch (RuntimeException unavailableProvider) {
            discardGame();
            providerUnavailable();
        }
    }

    private class LocalClient extends WebViewClient {
        @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
            Uri uri = request.getUrl();
            if (!HOST.equalsIgnoreCase(uri.getHost())) return null;
            WebResourceResponse local = assets.shouldInterceptRequest(uri);
            if (local != null) return local;
            return new WebResourceResponse("text/plain", "utf-8", 404, "Not Found",
                    Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
        }

        @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            Uri uri = request.getUrl();
            return !("https".equals(uri.getScheme()) && HOST.equals(uri.getHost()) &&
                    "/assets/index.html".equals(uri.getPath()) && uri.getPort() == -1 && uri.getUserInfo() == null);
        }
    }

    @TargetApi(26)
    private final class RecoverableClient extends LocalClient {
        @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
            if (view == game) {
                discardGame();
                if (!isFinishing() && !isDestroyed()) {
                    providerUnavailable();
                }
            }
            return true;
        }
    }

    private void discardGame() {
        WebView previous = game;
        game = null;
        if (previous != null) {
            if (previous.getParent() == screen) screen.removeView(previous);
            previous.destroy();
        }
    }

    private void returnToGame() {
        setResult(RETURNED);
        finish();
    }

    private void providerUnavailable() {
        setResult(PROVIDER_UNAVAILABLE);
        finish();
    }

    @Override public void onBackPressed() { onGameBack(); }

    private void onGameBack() {
        if (game == null) {
            returnToGame();
            return;
        }
        game.evaluateJavascript("typeof window.tundraBack === 'function' && window.tundraBack() === true",
                handled -> { if (!"true".equals(handled)) returnToGame(); });
    }

    private void importLocal() {
        if (game == null || game.getUrl() == null ||
                !HOST.equals(Uri.parse(game.getUrl()).getHost())) return;
        game.evaluateJavascript("localStorage.getItem('tundra.local.v1')", value -> {
            try {
                Object decoded = new org.json.JSONTokener(value).nextValue();
                if (decoded instanceof String && ((String) decoded).length() <= 128000) {
                    new org.json.JSONObject((String) decoded);
                    setResult(RESULT_OK, new Intent().putExtra("archived-record", (String) decoded));
                    finish();
                    return;
                }
            } catch (org.json.JSONException ignored) { /* Report the unavailable record below. */ }
            android.widget.Toast.makeText(this, R.string.archive_missing, android.widget.Toast.LENGTH_LONG).show();
        });
    }

    @Override protected void onPause() {
        if (game != null) game.onPause();
        super.onPause();
    }

    @Override protected void onResume() {
        super.onResume();
        if (game != null) game.onResume();
    }

    @Override protected void onDestroy() {
        discardGame();
        super.onDestroy();
    }
}
