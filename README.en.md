# SayAll

[简体中文](README.md)

[Website](https://sayall.app/en/) · [Setup tutorial](https://sayall.app/en/tutorial/) · [Weibo](https://weibo.com/getSayAll)

<p>
  <a href="https://github.com/HD838A/remote-mic-app/stargazers">
    <img src="https://img.shields.io/github/stars/HD838A/remote-mic-app?style=social" alt="GitHub Stars">
  </a>
</p>

<table>
  <tr>
    <td align="center">
      <a href="Screenshots/douyin-sayall.jpg"><img src="Screenshots/douyin-sayall.jpg" alt="SayAll.App Douyin QR code for GetSayAll" width="220"></a><br>
      <strong>Douyin · GetSayAll</strong><br>
      Save this image, then scan it in Douyin
    </td>
    <td align="center">
      <a href="Screenshots/xhs-sayall.jpg"><img src="Screenshots/xhs-sayall.jpg" alt="SayAll Xiaohongshu QR code" width="220"></a><br>
      <strong>Xiaohongshu</strong><br>
      Scan to follow SayAll
    </td>
  </tr>
</table>

## Video introduction

“Possibly the least tool-like tool I have used lately” shows how SayAll App turns a Bluetooth voice remote into a new way to express ideas, control your Mac, and work with AI. The video is in Chinese.

<p align="center">
  <a href="https://www.bilibili.com/video/BV13Pep6BEXe">
    <img src="Screenshots/video-introduction-cover.jpg" alt="Video cover for Possibly the least tool-like tool I have used lately" width="960">
  </a>
</p>

<p align="center"><a href="https://www.bilibili.com/video/BV13Pep6BEXe">Click the cover or watch the original video on Bilibili</a></p>

Video by [可乐不甜的跑焦日记](https://space.bilibili.com/327214328)

> 3D-printed Xiaomi Bluetooth Remote 2 Pro shell by the same creator: [View it on MakerWorld](https://makerworld.com.cn/zh/models/2965815-vibegrip-ma-shang-wo-wei-vibe-coding-zuo-de-xiao-m?appSharePlatform=sayall.app)

## Windows version

The Windows version of SayAll is now available as a stable release. It supports Xiaomi Bluetooth Remote 2 (RC001) and 2 Pro (RC003):

- Supports Typeless, Vokie, and other voice input tools; you can also send only the remote audio to the selected virtual microphone.
- The hold-to-talk shortcut can be `Ctrl + Win`, Right Alt, or Left Alt.
- Buttons can run single-click, double-click, and long-press actions, including shortcuts and opening apps.

Supports 64-bit Windows 10 version 1809 or later. The Windows installer is not code-signed yet, so SmartScreen may appear on first launch. Download only from the official GitHub Releases. If the prompt appears, verify the source and follow the installation guide. Do not disable SmartScreen, antivirus, or other security settings.

[Download Windows stable](https://github.com/GetSayAll/remote-mic-app-windows/releases/)

iOS release: [SayAll on the App Store](https://apps.apple.com/app/sayall/id6797208067)

The Mac app continues to be distributed directly. Mac App Store submission is paused, while the current App Store launch focus is the iOS app.

![SayAll — a voice remote for Vibe Coding](Screenshots/Remote-Mic-Introduce-1.png)

**SayAll does more than listen. It also acts and helps you remember.**

**Speak to type. Press once to do more. Revisit what you said.**

SayAll is a macOS app that turns a compatible Bluetooth voice remote into a wireless microphone for your Mac. It starts with effortless voice input, then connects common actions and the words you explicitly choose to keep.

SayAll is built natively with SwiftUI. While running in the background, it uses less than 0.5% CPU and under 200 MB of memory—lighter than a single Chrome tab.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Screenshots/connection-and-voice-dark-en.png">
  <img alt="Connection and Voice settings" src="Screenshots/connection-and-voice-en.png">
</picture>

## SayAll does more than listen

### Speak to type

Hold to speak and release to stop. Add text to the app you are using without interrupting a meeting or pausing your music. SayAll does not automatically change the Mac's default input or output devices.

### Press once to do more (new capability, real-world validation in progress)

Action sequences can run several supported local steps in order, then bind them to a click, double-click, or long press. They are designed for stable, repeatable workflows—not arbitrary scripts, unlimited automation, or remote execution.

### Reflections (candidate capability awaiting full voice validation)

After you enable Reflections, SayAll keeps only final text entered through SayAll and organizes it by app and date on this Mac.

- Reflections is off by default.
- No audio is saved by default. You can enable **Save Original Audio** on the Reflections page; recordings stay on this Mac and can be played, exported, and deleted.
- It does not read complete conversations, other people's replies, or surrounding text.
- There is no cloud sync or cross-device sync.
- SayAll does not upload Reflections data.

## Requirements

- Apple Silicon Mac with macOS 14 or later, or Intel Mac with macOS 13 or later
- Xiaomi Bluetooth Remote 2 (RC001) or 2 Pro (RC003)
- For voice input, install the compatible microphone included with the installer, or use an existing loopback device such as BlackHole 2ch
- A separately installed voice input tool that turns audio from the virtual microphone into text

## Download and install

- Backup download: [Baidu Netdisk](https://pan.baidu.com/s/1yuBRBCDEWnnwfzbxye5rnQ?pwd=9qhx). Access code: `9qhx`; [Quark Netdisk](https://pan.quark.cn/s/073337763451). Access code: `bhMd`.

- Setup tutorial: [Open the website tutorial](https://sayall.app/en/tutorial/).

- Latest stable release: Apple Silicon uses the [official download entry](https://download.sayall.app/mac/stable/apple); Intel uses the [official download entry](https://download.sayall.app/mac/stable/intel).
- Latest preview: Apple Silicon uses the [official preview entry](https://download.sayall.app/mac/preview/apple); Intel uses the [official preview entry](https://download.sayall.app/mac/preview/intel). You can also open [GitHub Releases](https://github.com/HD838A/remote-mic-app/releases) and choose the newest macOS candidate marked **Pre-release**.

Release assets use the version and Build in their names: `SayAll-VERSION-BUILD-AppleSilicon-install.pkg` for Apple Silicon and `SayAll-VERSION-BUILD-Intel-install.pkg` for Intel. They are not interchangeable. The matching uninstallers are `SayAll-VERSION-BUILD-AppleSilicon-uninstall.pkg` and `SayAll-VERSION-BUILD-Intel-uninstall.pkg`.

Run the matching Installer PKG. It installs **SayAll.app** and checks the existing compatible microphone (shown as **SayAll** on new installations and **MiRemoteV 2ch** on older ones). A healthy compatible driver is kept in place; a missing or unusable driver is installed or updated. The installer shows the same privacy policy as the official website after the Introduction; you must complete that system confirmation before installation can continue. Advanced users who need only the app can download the app-only ZIP from the same Release.

Starting with v1.3.0, official release packages are signed with an Apple Developer ID and notarized by Apple. Download through the official download entries, this project's GitHub Releases, or the Netdisk backup links above. Verify the GitHub asset digest or the PKG signature.

## First use

1. Turn on Bluetooth in System Settings.
2. Hold the remote Home and Menu buttons together to enter pairing mode.
3. Pair the device named MI RC, Xiaomi Bluetooth Remote 2, Xiaomi Bluetooth Remote 2 Pro, or 小米蓝牙语音遥控器.
4. Launch SayAll and grant Bluetooth, Input Monitoring, and Accessibility in the first-run guide. macOS 27.0–27.2 calls Accessibility “Device Control and Data Access”, and macOS 27.3 and later calls it “System & App Protection Override”; SayAll shows the matching name and authorization steps for your macOS version.
5. Input Monitoring reads physical buttons and supports voice input; Accessibility runs voice shortcuts and custom button actions. Fully quit and reopen the app after granting access.

Device cards in **Connection & Voice** and **Button Mapping** prefer the custom name from macOS Bluetooth settings. Duplicate names are numbered from 1; unnamed devices keep their existing model numbering. After renaming, return to SayAll or reopen the relevant page to refresh. Offline devices keep their last known name.

The menu bar icon is dimmed when no device is connected and remains clickable. Any active connection restores its normal appearance; voice transmission uses the active icon. Hover to read the current status. A connection does not mean audio or input permissions are ready.

By default, SayAll shows both its Dock and menu bar icons at launch.

- Click the Dock icon to open Settings.
- Left-click or right-click the menu bar icon to show the same status menu.
- Open the menu to see the remote’s battery level below the connection status. When several remotes are connected, the menu identifies each reading by name.
- Choose **Open Main Window…** at the top to open or activate the main window. Connection status, reconnect, logs, About, version, update, GitHub, language, and Quit actions remain below it.

SayAll opens its main window by default on ordinary launches. The **About** page in the Settings sidebar provides version, update, version history, glossary, GitHub, language, Dock display, and launch controls. Turn off **Open main window at launch** to start in the background. SayAll still opens the main window after an update or when both icons are disabled. Turn off **Show app icon in the Dock** to hide the icon after closing the main window. Reopen the window from the menu bar to show the Dock icon again. macOS manages icons pinned in the Dock.

**App Language** displays **System Default**, **简体中文**, and **English** together. The settings window, status text, menu, and built-in help follow the selection. System permission prompts and third-party panels continue to use the language selected by macOS when they are next opened.

The app checks for updates once per day and asks before installing a newer version; it does not silently download or install updates. **Check for Updates…** is available from both the About page and the right-click menu. **Check for pre-release updates** on the About page is off by default; when enabled, automatic and manual checks also include the latest candidate from the preview channel. Sparkle updates the app bundle only; the compatible microphone driver is managed by the standalone Installer PKG. If an older installation still uses the Remote Mic.app or 无线麦.app path, an in-app update keeps that existing path. Run a new Installer PKG once to migrate it to the canonical SayAll.app filename.

## Use voice input

1. Select **Connection** in the sidebar and find **Voice devices**.
2. Click **Refresh Devices**.
3. Select **SayAll** (shown as **MiRemoteV 2ch** on older installations) or another installed loopback device.
4. Choose the same device as the microphone in the app that receives dictation or voice input.
5. Click the target text field, hold the remote voice button to speak, then release it to finish.

Under **Button Mapping**, the voice-button area lets you choose the default Fn/Globe behavior, a Left Command hold, a Right Command hold, a Left Option hold, or a Right Option hold. Modifier-key modes require SayAll Accessibility permission (called Device Control and Data Access on macOS 27.0–27.2 and System & App Protection Override on macOS 27.3 and later) and press the selected key when voice starts, then release it when voice ends. The target voice app must support that standalone key; many apps merge both sides into a generic modifier, so verify the target app directly. Pressing another key while the modifier is held may trigger a modifier shortcut. Right Option is the least-used modifier, making it a good dedicated voice trigger, and several voice input tools accept it as their trigger key.

Fn remains the default because it directly matches Fn-hold voice entry, Fn-tap entry in Typeless, and the remote's hold-to-capture/release-to-stop lifecycle. F18, F19, F20, or other uncommon keys could be added technically, but this version does not offer an arbitrary voice-key binding: the target voice app must use the same key, and every control source, permission state, and input-source switch must share one paired press/release lifecycle. Ordinary remote buttons can still use F1–F20 shortcuts.

The voice button has no single-tap, double-tap, or long-press side effects. It is reserved for the low-latency press-to-start and release-to-stop voice session. To focus the frontmost app's input field, choose **Focus Input Field** under a normal button's **Custom Actions**; it uses macOS Accessibility and never reads the field contents.

To confirm the audio path, send a one-second test tone or inspect input level in QuickTime Player's **New Audio Recording** window.

### Typeless compatibility

Tap-to-toggle voice tools such as Typeless are incompatible with the Xiaomi Bluetooth Remote 2 and 2 Pro's default Fn-hold behavior. Enable **Simulate Fn Tap on Voice Key** in the voice-button area under **Button Mapping** to send one Fn tap when the voice stream starts and a matching tap after queued audio drains. Typeless and SayAll must still select the same loopback device, and SayAll needs Accessibility permission (called Device Control and Data Access on macOS 27.0–27.2 and System & App Protection Override on macOS 27.3 and later).

You must still **hold the Xiaomi Bluetooth Remote 2 or 2 Pro voice key while speaking and release it to finish**. Both remote firmwares stop microphone audio when the key is released, so this is not continuous or hands-free recording. The mode is off by default; keep it off for Fn-hold tools. Missing permission or incomplete remote HID mapping automatically disables the mode and restores the default Fn-hold mapping.

## Customize remote buttons

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Screenshots/key-mapping-dark-en.png">
  <img alt="Button mapping settings" src="Screenshots/key-mapping-en.png">
</picture>

Open **Button Mapping** and enable custom mapping to change direction, OK, Back, Home, Menu, TV, Power, and volume buttons.

Each ordinary button supports a single-click action and optional double-click and long-press actions. Available actions include keyboard input, system volume, playback control, launching installed apps, focusing the frontmost input field, and custom keyboard shortcuts. A shortcut can be chosen from common combinations such as Copy, Paste, and Spotlight, assembled from an on-page standard keyboard with modifiers, F1–F20, navigation keys, a numeric keypad, or standalone left/right modifiers, or recorded from a physical keyboard as before.

**Open Custom App** lets you select any local `.app`, then either open it only, send its focus shortcut after activation, or record a target input field once and focus it automatically. Re-record the target if an app update changes its interface. SayAll does not use fixed screen coordinates or save text from the input field.

- Without double-click or long-press configuration, single-click keeps its immediate response and hold-to-repeat behavior.
- A double-click waits about 0.3 seconds by default so the app can distinguish a single click.
- A long press triggers after about 0.55 seconds by default and suppresses the single-click action.
- You can learn or adjust both timings per remote model under **Button speed**.
- By default, buttons with a configured double-click or long-press do not hold-repeat, preventing multiple actions from firing at once; the remote Left and Right buttons can be changed to **Hold down** or **Hold down after long press** in their hold settings.

The voice button is always reserved for voice input and does not participate in ordinary button mapping; choose Fn/Globe, Left Command, Right Command, or Right Option hold in its dedicated area.

## Profile and usage statistics

The **Profile** page shows remote button presses, voice duration, the longest individual voice sessions, and a usage calendar for the selected day, week, or all-time range. All statistics stay on this Mac and are never uploaded.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Screenshots/statistics-dark-en.png">
  <img alt="SayAll profile and usage statistics" src="Screenshots/statistics-en.png">
</picture>

## Permissions and privacy

- Bluetooth: connect to the remote and receive voice.
- Input Monitoring: read physical remote buttons and support voice input.
- Accessibility (called Device Control and Data Access on macOS 27.0–27.2 and System & App Protection Override on macOS 27.3 and later): run voice shortcuts and custom button actions.

SayAll does not upload or save voice by default. If you enable **Save Original Audio**, recordings stay on this Mac and can be played, exported, and deleted on the Reflections page. Remote voice does not change the system default input or output device; only the Mac microphone fallback switches the macOS input device when you select one. Logs do not contain voice content, Bluetooth addresses, or peripheral identifiers.

## Uninstall

1. Quit SayAll.
2. Download and run the uninstaller from the [official uninstaller entry](https://download.sayall.app/mac/uninstall); you can also download the architecture-matching uninstaller whose name contains the current `VERSION-BUILD` from the same GitHub Release.

The uninstaller also clears the optional remote component installation receipt and removes the current user's Dock item that points to the uninstalled app. It does not change or remove BlackHole, app settings, logs, history, or recordings.

When installing over an older release, the installer recognizes legacy `/Applications/Remote Mic.app` and `/Applications/无线麦.app` bundles only when their bundle identifier is `com.hd838a.RemoteMic`. After the new **SayAll.app** has been installed and verified, matching legacy bundles are moved to Trash with collision-safe names so they remain recoverable. If Trash is unavailable, or a bundle at either legacy path is unrelated, it is left untouched.

## Troubleshooting

Read the [Troubleshooting Guide](TROUBLESHOOTING.en.md) first. The complete onboarding flow is in the [First-Install Guide](Resources/首次安装说明.en.md).

Before developing any new feature, everyone—including the repository owner, maintainers, external contributors, and automated agents—must read and follow the canonical [New Feature Development Policy](FEATURE_DEVELOPMENT.md).

For development, build, protocol, test, and release details, see the [Technical Documentation](TECHNICAL.en.md). Branch and pull-request management is defined in the [Branch and Commit Management Policy](BRANCH_MANAGEMENT.md).

## ⭐ Star History

<p align="center">
  <a href="https://github.com/HD838A/remote-mic-app/stargazers">
    <img src="https://raw.githubusercontent.com/HD838A/remote-mic-app/star-history/assets/star-history.svg" alt="Star History Chart" width="100%">
  </a>
</p>

## License and sources

The macOS app, driver, and related software code in this repository are GPL-3.0-only. The iOS app is now maintained in a separate private repository and continues to be distributed through the App Store link above. The macOS app logo and app icon are proprietary brand assets that require a separate grant; see [LOGO-LICENSE.en.md](LOGO-LICENSE.en.md). Full copyright and third-party information is available in [COPYRIGHT.en.md](COPYRIGHT.en.md) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

The project was originally forked from [nijez/open-voice-bridge](https://github.com/nijez/open-voice-bridge) and is now maintained independently in this repository.

The MiRemoteV 2ch naming and USB-transport compatibility approach for device enumeration were informed by [VincentKingHsu/MiRemoteVoice](https://github.com/VincentKingHsu/MiRemoteVoice) v1.0.0-beta.1 (MIT). This project does not reuse that project's binary replacement script. Instead, it independently derives MiRemoteV2ch.driver from [ExistentialAudio/BlackHole](https://github.com/ExistentialAudio/BlackHole) v0.7.1 at commit e2b22aaaba4e507a097131704bf96dabc004d9cf under GPL-3.0. The driver has a separate identity, coexists with BlackHole, and never overwrites or removes BlackHole files.

## Other projects

- [Vibe PPT Web Template](https://github.com/GetSayAll/vibe-ppt-web-template)
- [Claude Code Config](https://github.com/HD838A/claude-code-config)
- [DJI 4G Mac](https://github.com/HD838A/dji-4g-mac)
