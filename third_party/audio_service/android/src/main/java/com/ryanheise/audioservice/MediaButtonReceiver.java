package com.ryanheise.audioservice;

import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

public class MediaButtonReceiver extends androidx.media.session.MediaButtonReceiver {
    public static final String ACTION_NOTIFICATION_DELETE = "com.ryanheise.audioservice.intent.action.ACTION_NOTIFICATION_DELETE";
    public static final String ACTION_CUSTOM_ACTION = "com.ryanheise.audioservice.intent.action.ACTION_CUSTOM_ACTION";
    public static final String EXTRA_CUSTOM_ACTION_NAME = "custom_action_name";
    public static final String EXTRA_CUSTOM_ACTION_EXTRAS = "custom_action_extras";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent != null
                && ACTION_CUSTOM_ACTION.equals(intent.getAction())
                && AudioService.instance != null) {
            String name = intent.getStringExtra(EXTRA_CUSTOM_ACTION_NAME);
            Bundle extras = intent.getBundleExtra(EXTRA_CUSTOM_ACTION_EXTRAS);
            if (name != null) {
                AudioService.instance.handleCustomActionFromBroadcast(name, extras);
            }
            return;
        }
        if (intent != null
                && ACTION_NOTIFICATION_DELETE.equals(intent.getAction())
                && AudioService.instance != null) {
            AudioService.instance.handleDeleteNotification();
            return;
        }
        super.onReceive(context, intent);
    }
}
