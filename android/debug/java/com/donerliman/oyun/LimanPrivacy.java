package com.donerliman.oyun;

import android.app.Activity;
import android.util.Log;
import java.util.Collections;
import java.util.Set;

import com.google.android.ump.ConsentInformation;
import com.google.android.ump.ConsentRequestParameters;
import com.google.android.ump.FormError;
import com.google.android.ump.UserMessagingPlatform;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

/**
 * SDK-only consent gate for the Android debug template. Poing 5.1 exposes
 * consent status. UMP's actual canRequestAds() and combined load/show API
 * are needed to decide whether the game may issue a rewarded request.
 */
public final class LimanPrivacy extends GodotPlugin {
    private static final SignalInfo RESULT = new SignalInfo("privacy_result",
            String.class, String.class, String.class);
    private ConsentInformation consent;
    private boolean refreshing;
    private String operation = "";
    private String requestId = "";
    private long serial;
    private boolean fresh;

    public LimanPrivacy(Godot godot) { super(godot); }
    @Override public String getPluginName() { return "LimanPrivacy"; }
    @Override public Set<SignalInfo> getPluginSignals() { return Collections.singleton(RESULT); }

    @UsedByGodot public void refresh(String id, String action) {
        runOnUiThread(() -> {
            Activity activity = getActivity();
            if (!action.equals("launch") && !action.equals("privacy") && !action.equals("watch")) return;
            if (activity == null || activity.isFinishing() || activity.isDestroyed()) {
                emitSignal(RESULT, id, action, "error");
                return;
            }
            if (refreshing) {
                // An explicit choice can join the launch-time refresh. No
                // second form or request is issued by a duplicate button tap.
                if (operation.equals("launch") && !action.equals("launch")) {
                    requestId = id;
                    operation = action;
                } else {
                    emitSignal(RESULT, id, action, "busy");
                }
                return;
            }
            requestId = id;
            operation = action;
            refreshing = true;
            fresh = false;
            final long generation = ++serial;
            try {
                consent = UserMessagingPlatform.getConsentInformation(activity);
                // No audience assumptions or forced geography. The official
                // Google demo app ID is embedded only in the debug manifest.
                ConsentRequestParameters parameters = new ConsentRequestParameters.Builder().build();
                consent.requestConsentInfoUpdate(activity, parameters, () -> {
                    if (generation != serial) return;
                    fresh = true;
                    if (operation.equals("watch")) {
                        UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity,
                                error -> finish(generation, error));
                    } else if (operation.equals("privacy") && consent.getPrivacyOptionsRequirementStatus()
                            == ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED) {
                        UserMessagingPlatform.showPrivacyOptionsForm(activity,
                                error -> finish(generation, error));
                    } else {
                        finish(generation, null);
                    }
                }, error -> finish(generation, error));
            } catch (RuntimeException e) {
                Log.w("DL_NATIVE", "UMP unavailable " + e.getClass().getSimpleName());
                fail(generation);
            }
        });
    }

    private void fail(long generation) {
        if (generation != serial || !refreshing) return;
        fresh = false;
        refreshing = false;
        emitSignal(RESULT, requestId, operation, "error");
    }

    private void finish(long generation, FormError error) {
        if (generation != serial || !refreshing) return;
        if (error != null) {
            Log.w("DL_NATIVE", "UMP error code " + error.getErrorCode());
            fail(generation);
            return;
        }
        refreshing = false;
        boolean allowed = fresh && consent.canRequestAds();
        boolean required = consent.getPrivacyOptionsRequirementStatus()
                == ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED;
        Log.i("DL_NATIVE", "UMP " + operation + " canRequestAds=" + allowed +
                " privacyRequired=" + required);
        String status = operation.equals("privacy") ? (required ? "updated" : "optional")
                : (allowed ? "allowed" : "blocked");
        emitSignal(RESULT, requestId, operation, status);
    }

    @UsedByGodot public void cancelRequest(String id) {
        runOnUiThread(() -> {
            if (requestId.equals(id)) {
                ++serial;
                fresh = false;
                refreshing = false;
            }
        });
    }

    @UsedByGodot public void checkGate(String id, String stage) {
        runOnUiThread(() -> {
            boolean allowed = fresh && !refreshing && "watch".equals(operation)
                    && requestId.equals(id) && consent != null && consent.canRequestAds();
            emitSignal(RESULT, id, stage, allowed ? "allowed" : "blocked");
        });
    }
}
