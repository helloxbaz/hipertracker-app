/// Which build this is. The Play Store build (`--dart-define=STORE=play`, package com.hipersign.hipertracker)
/// gets its updates from Google Play, so it has no in-app APK updater, and it runs without Firebase.
/// The direct build (the APK on GitHub, package org.traccar.client) keeps both.
const bool playStore = String.fromEnvironment('STORE') == 'play';
