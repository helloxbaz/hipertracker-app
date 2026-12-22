/// Which build this is (`--dart-define=STORE=...`):
///  - direct (no STORE): the APK on GitHub, package org.traccar.client, with the in-app updater and Firebase.
///  - play: Google Play, package com.hipersign.hipertracker, updated by Play, no Firebase yet.
///  - appstore: iPhone, bundle com.hipersign.hipertracker, updated by the App Store / TestFlight, no Firebase yet.
const String store = String.fromEnvironment('STORE');
const bool playStore = store == 'play';
const bool appStore = store == 'appstore';

/// Firebase (crash reports, server push) is only set up for the direct build's package so far.
const bool useFirebase = store == '';
