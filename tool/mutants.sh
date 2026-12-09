#!/usr/bin/env bash
# Breaks the SDK one way at a time and checks that the named test fails, then restores the file.
# Run from the repo root with a clean working tree: tool/mutants.sh
# Where flutter test cannot run, set PURETEST to the path of sdk-puretest.sh to run the pure-Dart
# tests on the Dart VM instead, and GROUP=inapp to run only the in-app mutants. SHOW=1 prints the
# failing assertion of each caught mutant.
set -uo pipefail
cd "$(dirname "$0")/.."
if ! git diff --quiet -- lib; then echo "lib/ has uncommitted changes; commit or stash first" >&2; exit 2; fi

survived=0
run_test() { # test file, test name
  if [ -n "${PURETEST:-}" ]; then bash "$PURETEST" "$PWD" "$1" --plain-name "$2"
  else flutter test "$1" --plain-name "$2"; fi
}
mutant() { # file, original, replacement, test file, test name
  local file=$1 from=$2 to=$3 tfile=$4 name=$5
  if ! FROM="$from" TO="$to" perl -0pi -e '$c = s/\Q$ENV{FROM}\E/$ENV{TO}/; END { exit($c ? 0 : 1) }' "$file"; then
    echo "NOT APPLIED  $name ($file)"; survived=1; git checkout -q -- "$file"; return
  fi
  local out
  if out=$(run_test "$tfile" "$name" 2>&1); then
    echo "SURVIVED     $name"; survived=1
  else
    echo "caught       $name"
    if [ -n "${SHOW:-}" ]; then grep -E '^ +(Expected|Actual|Which):' <<<"$out" | head -6 | sed 's/^/               /'; fi
  fi
  git checkout -q -- "$file"
}

if [ "${GROUP:-all}" = all ]; then
Q=lib/src/core/queue.dart E=lib/src/core/engine.dart P=lib/src/notifications/payload.dart
T=lib/src/core/tracking.dart A=lib/src/api/api.dart
mutant $Q 'final op = _inFlight = _pending.first;' 'final op = _inFlight = _pending.last;' test/queue_test.dart 'runs operations in the order they were enqueued'
mutant $Q '_pending.insertAll(0, restored);' '' test/queue_test.dart 'persists pending operations and restores them in order in a new queue'
mutant $Q 'pow(2, min(attempt - 1, 20))' 'pow(2, min(attempt, 20))' test/queue_test.dart 'backs off exponentially from 2 s up to the 5 minute cap'
mutant $Q 'final wait = after ?? backoffFor(_attempt);' 'final wait = backoffFor(_attempt);' test/queue_test.dart 'waits for the backoff before retrying, and honours Retry-After'
mutant $Q 'if (!coalesce) {' 'if (true) {' test/queue_test.dart 'consecutive device syncs coalesce into one'
mutant $Q '_pending.last is SyncDevice &&' 'true &&' test/queue_test.dart 'a sync does not coalesce across another operation, which keeps order'
mutant $E 'queue.enabled = _initialized && _mayContactServer;' 'queue.enabled = _initialized;' test/engine_test.dart 'with consent required and not given, nothing is sent'
mutant $E 'if (id != null && opened.claim(id)) {' 'if (id != null) {' test/engine_test.dart 'a click posts one open per notification, even across restarts'
mutant $E 'await store.write(OpenedNotifications.storageKey, opened.encode());' '' test/engine_test.dart 'a click posts one open per notification, even across restarts'
mutant $E 'if (_sameMap(merged, state.tags)) return;' 'if (true) return;' test/engine_test.dart 'rapid tag changes become one update carrying the whole tag map'
mutant $E 'state.externalId = null;' '' test/engine_test.dart 'login and logout set and clear the external id'
mutant $E 'if (current == previous) return;' '' test/engine_test.dart 'observers fire on change only, with previous and current state'
mutant $E 'if (wasGranted != status.allowsDisplay) {' 'if (wasGranted == status.allowsDisplay) {' test/engine_test.dart 'observers fire on change only, with previous and current state'
mutant $E "ApiNotFound() => StepDrop('server does not support \$what (404)')," "ApiNotFound() => const StepRetry('404')," test/engine_test.dart 'a server without the phase 1 endpoints answers 404 and the SDK keeps working'
mutant $E 'if (state.deviceId == null) {' 'if (false) {' test/engine_test.dart 'an event restored ahead of any device sync registers the device itself'
mutant $E "display: !event.prevented" "display: true" test/engine_test.dart 'a foreground listener can hold a notification back and show it later'
mutant $E "_call('click listener', () => l(event));" "l(event);" test/engine_test.dart 'a throwing listener or platform call never reaches the app'
mutant $T 'now.difference(bg) < threshold' 'now.difference(bg) <= threshold' test/engine_test.dart 'sessions start on launch and after 30 s or more in the background'
mutant $T 'final previous = bg == null ? _carriedSeconds : _earlier.inSeconds;' 'final previous = bg == null ? _carriedSeconds : 0;' test/engine_test.dart 'sessions start on launch and after 30 s or more in the background'
mutant $T 'if (_sent.containsKey(name)) return false;' '' test/engine_test.dart 'a unique outcome is sent once per 24 hour window'
mutant $T '_sent.removeWhere((_, at) => now.difference(at) >= window);' '' test/engine_test.dart 'a unique outcome is sent once per 24 hour window'
mutant $P "title: _string(alertMap['title'])," "title: _string(alertMap['subtitle'])," test/payload_test.dart 'parses the APNs payload the Go provider renders'
mutant $P "collapseId: _string(payload['collapseKey'])," "collapseId: null," test/payload_test.dart 'parses the FCM message the Go provider renders'
mutant $P '..removeWhere((k, _) => ReservedKeys.all.contains(k));' ';' test/payload_test.dart 'parses the APNs payload the Go provider renders'
mutant $P $'    largeIcon,\n' '' test/payload_test.dart 'parses the data-only message the Go FCM provider renders in sdk mode'
mutant $P $'    badgeIncrement,\n' '' test/payload_test.dart 'parses the badge increment push the Go APNs provider renders'
mutant $A "on Exception catch (e) {
      return ApiRetry('network: \${e.runtimeType}');" "on Exception catch (e) {
      return ApiRejected(0, '\$e');" test/engine_test.dart 'works offline: retries with backoff and flushes in order when back online'
mutant lib/src/core/log.dart 'if (enabled(LogLevel.debug)) return t;' 'return t;' test/engine_test.dart 'the push token is not logged at info level'
mutant lib/src/platform/method_channel_platform.dart "{'group': group}" "{'groupKey': group}" test/method_channel_platform_test.dart 'sends each method with the documented name and arguments'
mutant lib/src/platform/method_channel_platform.dart "'click' => ClickEvent(payload(), e['actionId'] as String?)," "'click' => ClickEvent(payload(), null)," test/method_channel_platform_test.dart 'decodes every event type from the event channel and skips unknown ones'
fi

E=lib/src/core/engine.dart R=lib/src/inapp/rules.dart C=lib/src/inapp/controller.dart O=lib/src/core/operations.dart
RT=test/inapp_rules_test.dart CT=test/inapp_controller_test.dart ET=test/inapp_engine_test.dart
mutant $R "final String s => num.tryParse(s.trim())," "final String s => null," $RT 'greater_than and less_than need a numeric device value'
mutant $R "if (message is num && d != null) return d == message;" "" $RT 'equals compares numbers numerically, else as strings'
mutant $R "return device == null || !_equal(device, message);" "return device != null && !_equal(device, message);" $RT 'not_equals is the opposite of equals and holds for an absent key'
mutant $R "AppOpenTrigger() => ctx.appOpen," "AppOpenTrigger() => true," $CT 'app_open holds only at session start, not on a later trigger change'
mutant $R "m.triggers.every(" "m.triggers.any(" $RT 'a message needs every one of its triggers to hold'
mutant $R "return now.difference(seen.lastShownAt) >= m.frequency.minInterval;" "return true;" $CT 'a repeat message waits min_interval and stops after max_shows'
mutant $R "if (seen.shows >= m.frequency.maxShows) return false;" "" $CT 'a repeat message waits min_interval and stops after max_shows'
mutant $C "await store.write(ShowLedger.storageKey, ledger.encode());" "" $CT 'a once message does not show again in a later session, even after a restart'
mutant $R "if (a.priority != b.priority) return a.priority > b.priority;" "" $RT 'the highest priority wins, then the newest, then the larger id'
mutant $R "return a.createdAt.isAfter(b.createdAt);" "return a.createdAt.isBefore(b.createdAt);" $RT 'the highest priority wins, then the newest, then the larger id'
mutant $R "return a.id.compareTo(b.id) > 0;" "return a.id.compareTo(b.id) < 0;" $RT 'the highest priority wins, then the newest, then the larger id'
mutant $O "'at': occurredAt.toIso8601String()," "'at': DateTime.now().toUtc().toIso8601String()," $ET 'an impression queued when the app is killed is sent after restart with the same occurred_at'
mutant $E "            buttonId: buttonId,
            occurredAt: occurredAt," "            buttonId: buttonId,
            occurredAt: _clock()," $ET 'a retried impression keeps its occurred_at, so the server counts it once'
mutant $C "      _deferredEvents.addAll(events);" "" $CT 'only one message shows at a time; one triggered meanwhile shows after dismissal'
mutant $C "final r = await fetch(_etag);" "final r = await fetch(null);" $ET 'a restart sends the cached ETag, and a 304 shows from the cache'
mutant $C "await store.write(cacheKey, jsonEncode({'etag': etag, 'data': data}));" "" $ET 'a changed list replaces the cache and its ETag'
mutant $C "        log.info('In-app messages not fetched (\$reason); using the cache');" "        _messages = const [];" $ET 'after a 503 the cached list is kept and still shows'
mutant $C "if (_paused || !_foreground" "if (!_foreground" $CT 'paused holds messages back; resuming shows one whose triggers hold'
mutant $C "    _settled = true;
    await enqueue(" "    await enqueue(" $CT 'a click records no dismiss, and a double tap runs one action'
exit $survived
