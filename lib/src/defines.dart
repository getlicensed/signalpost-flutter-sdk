// ignore_for_file: constant_identifier_names

import 'dart:convert';

enum SPNotificationDisplayType { none, alert, notification }

enum SPNotificationActionType { opened, actionTaken }

/// Notification permission as the operating system reports it. Signalpost has no ephemeral state
/// (App Clips), so [ephemeral] is never returned.
enum SPNotificationPermission {
  notDetermined,
  denied,
  authorized,
  provisional,
  ephemeral,
}

/// How much the SDK prints, from nothing ([none]) to everything ([verbose]). Push tokens are
/// printed in full only at [debug] and [verbose].
enum SPLogLevel { none, fatal, error, warn, info, debug, verbose }

enum SPiOSSettings {
  autoPrompt,
  inAppAlerts,
  inAppLaunchUrl,
  promptBeforeOpeningPushUrl,
  inFocusDisplayOption,
}

enum SPSession { DIRECT, INDIRECT, UNATTRIBUTED, DISABLED }

enum SPCreateNotificationBadgeType { increase, setTo }

enum SPCreateNotificationDelayOption { timezone, lastActive }

/// The `jsonRepresentation()` text of every event and state class.
String prettyJson(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value);
