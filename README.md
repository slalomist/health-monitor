# Health Monitor

[English](README.md) · [Русский](README.ru.md)

Health Monitor is a menu bar app for Apple silicon Macs. Click the pulse icon to see CPU load, memory pressure, free disk space, battery health, and network speeds. Open a card for details. The panel refreshes about every three seconds while open.

## Screenshots

<p>
  <img src="Resources/health-monitor-overview-en.png" width="360" alt="Dark panel showing CPU load, temperature, memory, disk space, battery, devices, and network">
  <img src="Resources/health-monitor-details-en.png" width="360" alt="Light panel with expanded battery, device, and network readings">
</p>

The screenshots show the app with sample readings.

## Install

1. Download `Health-Monitor-1.2.0-macOS-arm64.zip` from the [v1.2.0 release](https://github.com/slalomist/health-monitor/releases/tag/v1.2.0).
2. Unzip it, move `Health Monitor.app` to Applications, and open it.
3. The app uses an ad hoc signature and has no Apple notarization. If macOS blocks the first launch, follow [Apple’s instructions for opening an app you trust](https://support.apple.com/en-us/102445).

Requires an Apple silicon Mac with macOS 14 or later. Tested on a MacBook Air M4. You can change the login launch setting at the bottom of the panel.

## Interface language

Health Monitor supports English and Russian. On launch it follows the preferred language order in macOS and defaults to English if neither language is listed. To choose a language specifically for Health Monitor, use System Settings → General → Language & Region → Applications, then reopen the app. [Apple’s language settings guide](https://support.apple.com/guide/mac-help/change-the-system-language-mh26684/mac)

## What it monitors

- **CPU and temperature.** See total CPU load and per-process usage. In the process list, 100% is one CPU core. On supported M4 Macs, the panel shows the highest available core temperature. It uses macOS thermal state to report thermal pressure.
- **Memory.** See used and compressed memory and the system’s memory pressure. A macOS memory warning changes the menu bar icon to a triangle. The memory card shows memory usage by app and lets you ask an app to quit after confirmation.
- **Storage, battery, and network.** See free space on the user’s APFS volume, Mac battery charge, maximum capacity, cycle count, and current Wi-Fi and Ethernet transfer rates.
- **Accessories.** See battery levels for supported connected devices. Readings vary by device and macOS version. Magic Mouse was verified.
- **iPhone battery.** An optional iCloud Drive file supplies the last value reported by a shortcut on the phone. The panel shows its age and hides it after 24 hours.

## Set up the iPhone battery reading

1. Open Shortcuts on an iPhone using the same iCloud Drive as the Mac. Create a shortcut that gets the battery level.
2. Add a Text action containing only that number. Add Save File and write to `Shortcuts/HealthMonitor.txt` in iCloud Drive. Turn off Ask Where to Save and turn on replacement of the existing file.
3. Run the shortcut once. After iCloud Drive syncs the file, open Health Monitor and allow up to 15 seconds for the reading. The file should contain one number from 0 to 100.
4. To refresh the value automatically, run the shortcut through an iPhone personal automation, such as when connecting or disconnecting a charger.

## Build and verify

Install Apple Command Line Tools on an Apple silicon Mac. The build uses Swift 6. Use a current SDK for Liquid Glass support on macOS 26.

```sh
bash scripts/build.sh
open 'build/Health Monitor.app'
bash scripts/check.sh "$(mktemp -d)"
```

Both scripts take an optional output directory. The check script validates the app bundle, its signature, and the calculations, then prints a diagnostic JSON snapshot. Device names may appear in that output. The temperature sensor key map references [Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift) and [SiliconScope](https://github.com/kennss/SiliconScope/blob/main/Sources/SiliconScopeCore/SensorCatalog.swift). The AppleSMC interface used for temperature readings may change across macOS versions.

## Usage rights

You may download and run Health Monitor. The source code is publicly viewable on GitHub. Copyright is reserved.
