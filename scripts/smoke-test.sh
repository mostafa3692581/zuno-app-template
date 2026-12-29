#!/usr/bin/env bash
# Zuno smoke test: prove that the APK really opens on a real Android emulator.
#
# Usage: scripts/smoke-test.sh <apk-file> [out-dir]
#
# The workflow boots the emulator and hands us a booted device; this script
# installs the APK over ADB, launches the app's main activity, waits, takes a
# screenshot, reads logcat for a crash, and writes a clear pass/fail:
#   out/smoke-test.png     what the phone showed
#   out/smoke-logcat.txt   the full logcat of the run
#   out/smoke-result.txt   result=pass|fail, reason=..., package=..., activity=...
# Exit code 0 = the app opened and stayed open, 1 = it did not.
#
# Nothing here is paid or external: adb, aapt and the emulator all come with the
# Android SDK that is already on the GitHub runner.
set -uo pipefail

APK="${1:-}"
OUT="${2:-out}"
WAIT_SECONDS="${SMOKE_WAIT_SECONDS:-12}"
BOOT_TIMEOUT="${SMOKE_BOOT_TIMEOUT:-240}"

mkdir -p "$OUT"
: > "$OUT/smoke-result.txt"

say() { printf '%s\n' "$*"; printf '%s\n' "$*" >> "$OUT/smoke-result.txt"; }
note() { [ -n "${GITHUB_STEP_SUMMARY:-}" ] && printf '%s\n' "$*" >> "$GITHUB_STEP_SUMMARY"; return 0; }
adbshell() { adb shell "$@" 2>/dev/null | tr -d '\r'; }

PKG=""
ACT=""

fail() {
  say "result=fail"
  say "reason=$1"
  say "package=$PKG"
  say "activity=$ACT"
  note "## ❌ التطبيق مفتحش على المحاكي"
  note ""
  note "**السبب:** $1"
  note ""
  note "- package: \`$PKG\`"
  note "- activity: \`$ACT\`"
  note "- الصورة واللوج في الـ artifacts باسم \`app-smoke\`."
  exit 1
}

pass() {
  say "result=pass"
  say "reason=$1"
  say "package=$PKG"
  say "activity=$ACT"
  note "## ✅ التطبيق فتح على محاكي أندرويد"
  note ""
  note "- package: \`$PKG\`"
  note "- activity: \`$ACT\`"
  note "- قعد شغال $WAIT_SECONDS ثانية من غير كراش، والصورة اللي شافها المستخدم في \`smoke-test.png\`."
  exit 0
}

# ---------- 1. the APK itself ----------
if [ -z "$APK" ] || [ ! -f "$APK" ]; then
  fail "مفيش ملف APK للاختبار (المسار: ${APK:-فاضي})"
fi
say "apk=$(basename "$APK")"
say "apk_bytes=$(wc -c < "$APK" | tr -d ' ')"

# ---------- 2. a booted device ----------
if ! command -v adb >/dev/null 2>&1; then
  fail "adb مش موجود على الـ runner"
fi
adb start-server >/dev/null 2>&1 || true
deadline=$((SECONDS + BOOT_TIMEOUT))
until [ "$(adbshell getprop sys.boot_completed)" = "1" ]; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    fail "المحاكي مقلعش في ${BOOT_TIMEOUT} ثانية"
  fi
  sleep 3
done
adb shell input keyevent 82 >/dev/null 2>&1 || true
say "device=$(adbshell getprop ro.build.version.release) (api $(adbshell getprop ro.build.version.sdk))"

# ---------- 3. who is this app ----------
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/usr/local/lib/android/sdk}}"
AAPT=""
for candidate in "$SDK"/build-tools/*/aapt "$SDK"/build-tools/*/aapt2; do
  if [ -x "$candidate" ]; then AAPT="$candidate"; break; fi
done
if [ -n "$AAPT" ]; then
  BADGING=$("$AAPT" dump badging "$APK" 2>/dev/null)
  PKG=$(printf '%s\n' "$BADGING" | sed -n "s/^package: name='\([^']*\)'.*/\1/p" | head -1)
  ACT=$(printf '%s\n' "$BADGING" | sed -n "s/^launchable-activity: name='\([^']*\)'.*/\1/p" | head -1)
fi
if [ -z "$PKG" ]; then
  # Same app id the build writes into capacitor.config.json, from package.json.
  PKG=$(node -e '
    try {
      const p = require("./package.json");
      let slug = String(p.name || "app").toLowerCase().replace(/[^a-z0-9]+/g, "");
      if (!/^[a-z]/.test(slug)) slug = "app" + slug;
      console.log((p.build && p.build.appId) || ("com.zuno." + (slug || "app")));
    } catch (e) {}
  ' 2>/dev/null)
fi
if [ -z "$PKG" ]; then
  fail "معرفتش أقرا اسم الباكدج من الـ APK"
fi
[ -z "$ACT" ] && ACT="$PKG.MainActivity"
say "package=$PKG"
say "activity=$ACT"

# ---------- 4. install ----------
INSTALL=$(adb install -r -g "$APK" 2>&1)
case "$INSTALL" in
  *Success*) say "install=ok" ;;
  *) fail "التثبيت فشل: $(printf '%s' "$INSTALL" | tail -3 | tr '\n' ' ')" ;;
esac

# ---------- 5. launch it ----------
adb logcat -c >/dev/null 2>&1 || true
START=$(adb shell am start -W -n "$PKG/$ACT" 2>&1 | tr -d '\r')
printf '%s\n' "$START" >> "$OUT/smoke-result.txt"
case "$START" in
  *"Error:"*|*"does not exist"*|*"Exception"*|*"Error type"*)
    fail "التطبيق مش عارف يفتح الـ activity: $(printf '%s' "$START" | tr '\n' ' ' | cut -c1-300)"
    ;;
esac

# ---------- 6. stay open? ----------
sleep "$WAIT_SECONDS"
PID=$(adbshell pidof "$PKG")
if [ -z "$PID" ]; then
  fail "التطبيق قفل أو وقع خلال ${WAIT_SECONDS} ثانية من الفتح"
fi
say "pid=$PID"

# ---------- 7. crash in the log ----------
adb logcat -d -v threadtime > "$OUT/smoke-logcat.txt" 2>/dev/null || true
awk -v pkg="$PKG" '
  /FATAL EXCEPTION/ { inblock = 1; block = $0; has = 0; n = 0; next }
  inblock {
    block = block "\n" $0; n++
    if (index($0, pkg) > 0) has = 1
    if (n >= 12) { if (has) print block "\n---"; inblock = 0 }
  }
' "$OUT/smoke-logcat.txt" > "$OUT/smoke-crash.txt"
ANR=$(grep -c "ANR in $PKG" "$OUT/smoke-logcat.txt" 2>/dev/null || true)
if [ -s "$OUT/smoke-crash.txt" ]; then
  say "crash=1"
  fail "التطبيق وقع بـ FATAL EXCEPTION: $(head -4 "$OUT/smoke-crash.txt" | tr '\n' ' ' | cut -c1-300)"
fi
if [ "${ANR:-0}" != "0" ]; then
  say "anr=1"
  fail "التطبيق علّق (ANR) على المحاكي"
fi

# ---------- 7b. a fatal JavaScript error in the app's own page ----------
# A Capacitor app whose JavaScript throws on load still starts, so every process
# check above passes and the user gets a blank screen with a green tick. Catch
# the code defects only - ReferenceError, TypeError, SyntaxError - because those
# are always the app's own bug. Network noise, failed fetches and warnings are
# not a verdict.
JS=$(grep -E 'Uncaught (ReferenceError|TypeError|SyntaxError)' "$OUT/smoke-logcat.txt" 2>/dev/null \
  | head -1 | sed 's/.*Uncaught/Uncaught/' | sed 's/".*$//' | sed 's/,.*$//' | cut -c1-300)
if [ -n "$JS" ]; then
  say "js_error=1"
  say "js_message=$JS"
  fail "التطبيق فتح بس الكود بتاعه وقع: $JS"
fi
say "js_errors=0"

# ---------- 8. the screenshot ----------
adb exec-out screencap -p > "$OUT/smoke-test.png" 2>/dev/null
PNG_BYTES=$(wc -c < "$OUT/smoke-test.png" 2>/dev/null | tr -d ' ')
PNG_MAGIC=$(head -c 4 "$OUT/smoke-test.png" 2>/dev/null | od -An -tx1 | tr -d ' \n')
if [ "${PNG_BYTES:-0}" -lt 5000 ] || [ "$PNG_MAGIC" != "89504e47" ]; then
  fail "مقدرتش أصوّر شاشة المحاكي (حجم الصورة: ${PNG_BYTES:-0} بايت)"
fi
say "screenshot=smoke-test.png (${PNG_BYTES} bytes)"

# ---------- 9. what is on screen (advice, not a verdict) ----------
FOCUS=$(adb shell dumpsys window 2>/dev/null | tr -d '\r' | grep -E 'mCurrentFocus|mFocusedApp' | head -2)
printf 'focus=%s\n' "$(printf '%s' "$FOCUS" | tr '\n' ' ')" >> "$OUT/smoke-result.txt"

pass "التطبيق فتح وقعد شغال"
