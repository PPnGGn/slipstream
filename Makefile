# Pigeon VPN bridge
generate-vpn-api:
	dart run pigeon \
	--input pigeons/vpn_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/vpn/data/vpn_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/VpnApi.g.kt \
	--kotlin_package "com.slipstream" \
	--swift_out ios/Runner/VpnApi.g.swift

# Remove generated Pigeon outputs
clean-vpn-api:
	rm -f lib/features/vpn/data/vpn_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/VpnApi.g.kt
	rm -f ios/Runner/VpnApi.g.swift


# Pigeon updater bridge (Android-only). Own Kotlin package: Pigeon emits a
# top-level FlutterError class per file, which clashes with VpnApi.g.kt if
# both sit in the same package.
generate-updater-api:
	dart run pigeon \
	--input pigeons/updater_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/update/data/updater_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/updater/UpdaterApi.g.kt \
	--kotlin_package "com.slipstream.updater"

# Remove generated Pigeon outputs
clean-updater-api:
	rm -f lib/features/update/data/updater_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/updater/UpdaterApi.g.kt


# Pigeon device info bridge. Own Kotlin package for the same FlutterError reason
# as above; the Swift output skips PigeonError (declared in VpnApi.g.swift).
generate-device-info-api:
	dart run pigeon \
	--input pigeons/device_info_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/client_identity/data/device_info_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/device/DeviceInfoApi.g.kt \
	--kotlin_package "com.slipstream.device" \
	--swift_out ios/Runner/DeviceInfoApi.g.swift

# Remove generated Pigeon outputs
clean-device-info-api:
	rm -f lib/features/client_identity/data/device_info_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/device/DeviceInfoApi.g.kt
	rm -f ios/Runner/DeviceInfoApi.g.swift


# Pigeon subscription sync bridge (Android-only background job). Own Kotlin
# package for the same FlutterError reason as above.
generate-sync-api:
	dart run pigeon \
	--input pigeons/sync_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/subscriptions/data/auto_update/sync_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/sync/SyncApi.g.kt \
	--kotlin_package "com.slipstream.sync"

# Remove generated Pigeon outputs
clean-sync-api:
	rm -f lib/features/subscriptions/data/auto_update/sync_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/sync/SyncApi.g.kt


# Pigeon installed-apps bridge (Android-only, for split tunneling). Own Kotlin
# package for the same FlutterError reason as above.
generate-installed-apps-api:
	dart run pigeon \
	--input pigeons/installed_apps_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/split_tunnel/data/installed_apps_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/apps/InstalledAppsApi.g.kt \
	--kotlin_package "com.slipstream.apps"

# Remove generated Pigeon outputs
clean-installed-apps-api:
	rm -f lib/features/split_tunnel/data/installed_apps_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/apps/InstalledAppsApi.g.kt


# All Pigeon bridges at once (needed after a fresh clone: *.g.dart is gitignored)
# Pigeon native preferences bridge (Android-only: the language and the alerts
# that the VPN service and the tile need while the app is closed). Own Kotlin
# package for the same FlutterError reason as above.
generate-native-prefs-api:
	dart run pigeon \
	--input pigeons/native_prefs_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/native_prefs/data/native_prefs_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/nativeprefs/NativePrefsApi.g.kt \
	--kotlin_package "com.slipstream.nativeprefs"

# Remove generated Pigeon outputs
clean-native-prefs-api:
	rm -f lib/features/native_prefs/data/native_prefs_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/nativeprefs/NativePrefsApi.g.kt

# Pigeon app alerts bridge (Android-only: notifications about subscriptions, raised
# by Dart and shown by Kotlin). Own Kotlin package for the same FlutterError reason.
generate-alerts-api:
	dart run pigeon \
	--input pigeons/alerts_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/notifications/data/alerts_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/alerts/AlertsApi.g.kt \
	--kotlin_package "com.slipstream.alerts"

clean-alerts-api:
	rm -f lib/features/notifications/data/alerts_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/alerts/AlertsApi.g.kt

# Pigeon Real delay bridge (Android-only: one request through one server, made
# by the core). Own Kotlin package for the same FlutterError reason as above.
generate-real-delay-api:
	dart run pigeon \
	--input pigeons/real_delay_api.dart \
	--copyright_header pigeons/copyright_header.txt \
	--dart_out lib/features/ping/data/real_delay_api.g.dart \
	--kotlin_out android/app/src/main/kotlin/com/slipstream/ping/RealDelayApi.g.kt \
	--kotlin_package "com.slipstream.ping"

clean-real-delay-api:
	rm -f lib/features/ping/data/real_delay_api.g.dart
	rm -f android/app/src/main/kotlin/com/slipstream/ping/RealDelayApi.g.kt


generate-pigeon: generate-vpn-api generate-updater-api generate-device-info-api generate-sync-api generate-installed-apps-api generate-native-prefs-api generate-real-delay-api generate-alerts-api


build-core-android:
	$(MAKE) -C ../slipstream-core bind-android


build-core-ios:
	$(MAKE) -C ../slipstream-core bind-ios
	rm -rf ios/Frameworks/slipstreamcore.xcframework
	mkdir -p ios/Frameworks
	cp -R ../slipstream-core/slipstreamcore-ios.xcframework ios/Frameworks/slipstreamcore.xcframework


# A downloaded subscription is a set of working servers with live credentials.
# Committed once, it stays in the history, in every tag and in every release
# source archive, and deleting the file later does not remove it. `make secrets`
# checks the tracked files, `make hooks` wires the same scan into git so it runs
# before every commit, `make secrets-history` audits what is already committed.
secrets:
	python3 tool/secrets_scan.py --tree

secrets-history:
	python3 tool/secrets_scan.py --history

secrets-test:
	python3 -m unittest discover -s tool/tests -p 'test_*.py'

hooks:
	git config core.hooksPath .githooks
	@echo "pre-commit hook enabled: .githooks/pre-commit"