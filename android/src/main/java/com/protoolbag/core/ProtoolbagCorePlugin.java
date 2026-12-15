package com.protoolbag.core;

import android.app.Activity;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.view.WindowManager;

import androidx.annotation.NonNull;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileReader;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.security.MessageDigest;
import java.security.cert.Certificate;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLPeerUnverifiedException;
import javax.net.ssl.SSLSocket;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;

/**
 * Native half of protoolbag_core. Java on purpose: the apps build with
 * android.builtInKotlin=false, a Kotlin plugin would need KGP wiring in every app.
 *
 * Channel "protoolbag_core/security":
 *  - chainSpkiSha256(host, port, timeoutMs) -> List of base64 SHA-256 of the SubjectPublicKeyInfo
 *    of every certificate the server sent (leaf first). The handshake uses the platform trust
 *    store and host-name verification, so an untrusted chain never reaches the comparison.
 *    Dart's HttpClient cannot expose the chain, this is why the probe is native.
 *  - rootChecks() -> List of names of the (heuristic) root checks that fired. Advisory only.
 *  - secureOn / secureOff: FLAG_SECURE on the activity window (screenshots, recents thumbnail).
 *  - deviceSummary() -> {manufacturer, model, osVersion}: device registry description (no hardware ids).
 *
 * Nothing here logs hosts, hashes or paths.
 */
public class ProtoolbagCorePlugin implements FlutterPlugin, MethodCallHandler, ActivityAware {
    private MethodChannel channel;
    private Activity activity;
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        channel = new MethodChannel(binding.getBinaryMessenger(), "protoolbag_core/security");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        if (channel != null) channel.setMethodCallHandler(null);
        channel = null;
    }

    @Override
    public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
        activity = binding.getActivity();
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        activity = null;
    }

    @Override
    public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
        activity = binding.getActivity();
    }

    @Override
    public void onDetachedFromActivity() {
        activity = null;
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull final Result result) {
        switch (call.method) {
            case "chainSpkiSha256": {
                final String host = call.argument("host");
                Integer portArg = call.argument("port");
                Integer timeoutArg = call.argument("timeoutMs");
                final int port = portArg == null ? 443 : portArg;
                final int timeoutMs = timeoutArg == null ? 8000 : timeoutArg;
                if (host == null || host.isEmpty()) {
                    result.error("BAD_ARGS", "host missing", null);
                    return;
                }
                executor.execute(new Runnable() {
                    @Override
                    public void run() {
                        try {
                            final List<String> hashes = chainSpki(host, port, timeoutMs);
                            main.post(new Runnable() {
                                @Override
                                public void run() {
                                    result.success(hashes);
                                }
                            });
                        } catch (final Exception e) {
                            // A platform-level pin-set rejection (network_security_config) surfaces
                            // as "Pin verification failed": report it as a rejection, not a probe failure.
                            final String code = rejectedByPlatformPins(e) ? "PIN_REJECTED" : "PROBE_FAILED";
                            main.post(new Runnable() {
                                @Override
                                public void run() {
                                    result.error(code, e.getClass().getSimpleName(), null);
                                }
                            });
                        }
                    }
                });
                break;
            }
            case "rootChecks":
                executor.execute(new Runnable() {
                    @Override
                    public void run() {
                        final List<String> fired = rootChecks();
                        main.post(new Runnable() {
                            @Override
                            public void run() {
                                result.success(fired);
                            }
                        });
                    }
                });
                break;
            case "secureOn":
                setSecure(true, result);
                break;
            case "secureOff":
                setSecure(false, result);
                break;
            case "deviceSummary": {
                // Device registry (account-devices): model name and OS version only.
                // No serial, IMEI, Android ID or advertising id is read.
                java.util.Map<String, Object> summary = new java.util.HashMap<>();
                summary.put("manufacturer", Build.MANUFACTURER);
                summary.put("model", Build.MODEL);
                summary.put("osVersion", Build.VERSION.RELEASE);
                result.success(summary);
                break;
            }
            default:
                result.notImplemented();
        }
    }

    private void setSecure(boolean on, Result result) {
        if (activity == null) {
            result.success(false);
            return;
        }
        if (on) {
            activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        } else {
            activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
        }
        result.success(true);
    }

    private static boolean rejectedByPlatformPins(Throwable e) {
        Throwable t = e;
        int depth = 0;
        while (t != null && depth < 8) {
            String m = t.getMessage();
            if (m != null && m.toLowerCase().contains("pin verification failed")) return true;
            t = t.getCause();
            depth++;
        }
        return false;
    }

    private static List<String> chainSpki(String host, int port, int timeoutMs) throws Exception {
        SSLContext ctx = SSLContext.getInstance("TLS");
        ctx.init(null, null, null); // default trust managers = system store + network_security_config
        Socket plain = new Socket();
        plain.connect(new InetSocketAddress(host, port), timeoutMs);
        plain.setSoTimeout(timeoutMs);
        SSLSocket socket = (SSLSocket) ctx.getSocketFactory().createSocket(plain, host, port, true);
        try {
            socket.startHandshake();
            if (!HttpsURLConnection.getDefaultHostnameVerifier().verify(host, socket.getSession())) {
                throw new SSLPeerUnverifiedException("hostname");
            }
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            List<String> out = new ArrayList<>();
            for (Certificate cert : socket.getSession().getPeerCertificates()) {
                // PublicKey.getEncoded() of an X.509 certificate key is the SubjectPublicKeyInfo DER.
                byte[] spki = cert.getPublicKey().getEncoded();
                out.add(Base64.encodeToString(digest.digest(spki), Base64.NO_WRAP));
            }
            return out;
        } finally {
            try {
                socket.close();
            } catch (Exception ignored) {
            }
        }
    }

    private static List<String> rootChecks() {
        List<String> fired = new ArrayList<>();
        try {
            String tags = Build.TAGS;
            if (tags != null && tags.contains("test-keys")) fired.add("test_keys");
        } catch (Exception ignored) {
        }
        String[] suPaths = {
                "/system/bin/su", "/system/xbin/su", "/sbin/su", "/system/su", "/su/bin/su",
                "/data/local/xbin/su", "/data/local/bin/su", "/data/local/su",
                "/system/sd/xbin/su", "/system/bin/failsafe/su",
        };
        if (anyExists(suPaths)) fired.add("su_binary");
        String[] rootAppPaths = {
                "/system/app/Superuser.apk", "/system/app/SuperSU.apk", "/sbin/.magisk",
                "/data/adb/magisk", "/system/xbin/daemonsu",
        };
        if (anyExists(rootAppPaths)) fired.add("root_management_files");
        try (BufferedReader r = new BufferedReader(new FileReader("/proc/mounts"))) {
            String line;
            while ((line = r.readLine()) != null) {
                String[] parts = line.split(" ");
                if (parts.length > 3 && "/system".equals(parts[1])) {
                    for (String opt : parts[3].split(",")) {
                        if ("rw".equals(opt)) {
                            fired.add("system_writable");
                            return fired;
                        }
                    }
                }
            }
        } catch (Exception ignored) {
        }
        return fired;
    }

    private static boolean anyExists(String[] paths) {
        for (String p : paths) {
            try {
                if (new File(p).exists()) return true;
            } catch (Exception ignored) {
            }
        }
        return false;
    }
}
