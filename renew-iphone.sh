#!/bin/sh
# Réinstalle l'app iPhone avant que son profil gratuit (Personal Team, 7 jours) n'expire. Lancé toutes les 6 h par
# ~/Library/LaunchAgents/com.nathanmarchant.doneko.renew-iphone.plist : ne fait rien tant qu'il reste plus de 2 jours,
# sinon compile le dernier commit de la branche en cours (jamais les modifications non commitées) et l'installe.
# L'iPhone doit être branché, ou sur le même Wi-Fi que le Mac. Usage manuel : ./renew-iphone.sh [--force]
set -eu
cd "$(dirname "$0")"
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin

stamp=build/iphone-expiry # expiration (secondes depuis 1970) du profil de l'app installée
src=build/renew-src
app=build/renew/Build/Products/Debug-iphoneos/DonekoiOS.app
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"

notify() { echo "$1"; osascript -e "display notification \"$1\" with title \"Doneko\"" || true; }
fail() { notify "$1"; exit 1; }

if [ "${1:-}" != --force ] && [ -f "$stamp" ] && [ $(($(cat "$stamp") - $(date +%s))) -gt 172800 ]; then exit 0; fi
date

line=$(xcrun devicectl list devices | grep 'iPhone.*physical' | head -1 || true)
udid=$(echo "$line" | grep -o '[0-9A-F]\{8\}-[0-9A-F]\{16\}' || true)
case "$line" in "" | *unavailable*) fail "iPhone injoignable : branche-le ou mets-le sur le même Wi-Fi pour réinstaller Doneko." ;; esac

# Sans profil en cache, Xcode en demande un neuf, valable 7 jours à partir de maintenant.
for p in "$profiles"/*.mobileprovision; do
	if [ -e "$p" ] && security cms -D -i "$p" 2>/dev/null | grep -qF ".com.nathanmarchant.doneko.ios</string>"; then rm "$p"; fi
done

rm -rf "$src" && mkdir -p "$src"
git archive HEAD | tar -x -C "$src"
(cd "$src" && xcodegen generate --quiet)
# En cas d'échec, surtout ne pas installer l'ancienne app de build/renew : son profil a expiré.
xcodebuild -project "$src/Doneko.xcodeproj" -scheme DonekoiOS -configuration Debug -destination "id=$udid" \
	-derivedDataPath build/renew -allowProvisioningUpdates -quiet build ||
	fail "Compilation de l'app iPhone impossible (compte Xcode ?) : voir ~/Library/Logs/Doneko-iPhone.log."
xcrun devicectl device install app --device "$udid" "$app" ||
	fail "Installation sur l'iPhone impossible : déverrouille-le, puis voir ~/Library/Logs/Doneko-iPhone.log."

expiry=$(security cms -D -i "$app/embedded.mobileprovision" | plutil -extract ExpirationDate raw -o - -)
date -j -u -f %Y-%m-%dT%H:%M:%SZ "$expiry" +%s >"$stamp"
notify "Doneko réinstallé sur l'iPhone, valable jusqu'au $(date -r "$(cat "$stamp")" '+%d/%m à %H:%M')."
