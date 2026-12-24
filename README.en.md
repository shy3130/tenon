<p align="center">
  <img src="Docs/Tenon.png" width="80" height="80" alt="Tenon app icon">
</p>

<h1 align="center">Tenon</h1>

<p align="center">A Mac menu bar app that helps prevent accidental ejection and erasure of external drives.</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-27272a?style=flat&labelColor=18181b" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift%206-zero%20dependencies-ea580c?style=flat&labelColor=18181b" alt="Swift 6 with zero dependencies">
  <a href="#what-tenon-covers"><img src="https://img.shields.io/badge/Protection-Eject%20%C2%B7%20Erase%20%C2%B7%20Terminal-0969da?style=flat&labelColor=18181b" alt="Eject, Erase, and Terminal Protection"></a>
  <img src="https://img.shields.io/badge/version-1.7.0%20Beta%202-52525b?style=flat&labelColor=18181b" alt="Version 1.7.0 Beta 2">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0%20%2F%20Commercial-2da44e?style=flat&labelColor=18181b" alt="GPL-3.0 and Commercial licensing"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

![The Studio SSD panel shows eject protection on the left and the confirmation for an intentional eject on the right](Docs/Panel-en.png)

A stray click on the eject icon in Finder can interrupt a project, a photo import, or a video edit. Choose the drives you use every day and Tenon will reject ordinary unmount and eject requests while it runs. When you need to unplug a drive, choose **Eject Once…**. Protection resumes the next time you connect it.

**Eject protection works without administrator privileges, Full Disk Access, or system extensions.** You can set up other safeguards as needed.

## Install and open Tenon

Tenon requires **macOS 14 or later**. This build uses an ad hoc signature and hasn’t been notarized by Apple.

1. Unzip the archive or [build from source](#build-and-test) to get `Tenon.app`.
2. In Finder, press `Shift + Command + G`, enter `~/Applications/`, and press Return to open **your personal Applications folder**. Drag `Tenon.app` there. Terminal safeguards require this location.
3. Double-click `Tenon.app`. Tenon runs in the menu bar without opening a main window. Once you see the drive icon, you can [add a drive](#quick-start) without changing any security settings.

If `~/Applications/` doesn’t exist, press `Shift + Command + H` in Finder to open your home folder and create a folder named `Applications`.

### If macOS blocks the first launch

> **Stop if macOS says the app is damaged, contains malware, or will damage your computer.** See [Apple’s examples of security alerts and settings](https://support.apple.com/en-us/102445).

If macOS **can’t verify the developer** or Apple **can’t check Tenon for malicious software**, dismiss the alert. Continue only if you trust the source and are sure the app hasn’t been tampered with.

1. Open **System Settings → Privacy & Security** and scroll down to **Security**.
2. Find the message that names **Tenon** and click **Open Anyway**. If you see **Open** first, click it and then choose **Open Anyway**.
3. Check the app name, authenticate if prompted, and confirm that you want to open Tenon. This only allows Tenon to run. Dialog protection requires [separate permission](#what-tenon-covers).

**Can’t find Open Anyway?** The button is usually available for [about an hour](https://support.apple.com/en-us/guide/mac-help/mh40616/mac) after you try to open the app. If that time has passed, double-click `Tenon.app` again, then return to System Settings. If your organization manages your Mac and the option is unavailable, contact your administrator.

## Quick start

1. Connect a drive. Click the drive icon in the menu bar and choose **Add Drive…**.
2. Under **Other drives**, click **Protect** next to the volume you want to protect.
3. Look for **Eject protection on** in green under the drive name. To add another drive later, right-click the menu bar icon and choose **Manage Drives…**.

Click the gear in the top-right corner of the panel to open **Settings**. Under **General**, you can enable **Launch at login** or change the language from **System Default** to Simplified Chinese or English.

## Eject or pause protection

| What you need | What to do |
| --- | --- |
| Unplug a drive | Save your work, choose **Eject Once…**, and confirm. Wait for macOS to finish before unplugging. |
| Perform maintenance | In **Settings → Drives**, turn off the switch for that drive and choose **Pause 10 Minutes**. Choose **Resume** to restore protection early. |
| Stop protecting a drive | Choose **Turn Off…** instead. Protection stays off after reconnecting until you enable it again. |

One physical drive can hold several volumes that appear separately in Finder. **Tenon protects individual volumes. Ejecting affects the entire drive.** If other volumes on the same drive are protected, pause those first, then choose **Eject Once…** on the remaining protected volume.

## What Tenon covers

| Feature | How it works |
| --- | --- |
| Finder erase protection | Enable it separately in **General**. With permission, Tenon tries to cancel recognized erase dialogs for protected volumes. |
| Disk Utility protection | With permission, Tenon tries to cancel erase, partition, delete-volume, and restore dialogs that target a protected drive. |
| Terminal safeguards | After setup, new interactive zsh sessions ask for a four-digit code before certain risky commands on **any drive**. Pressing Return without a code cancels the command. |
| Authentication | By default, pausing protection, turning it off, or quitting normally requires Touch ID or another method offered by macOS. |
| History | Tenon keeps up to 100 safety events locally, including the time, source, target, and outcome. It omits full command lines. |

Enhanced Protection is on by default in **Settings → Protection**. Finder and Disk Utility share one permission. If you see **Access unavailable**, follow the [permission guide](Docs/English.md#finder-and-disk-utility) to let Tenon control other apps. Both prompts disappear once macOS grants access. You can skip this step if you only need eject protection.

Terminal checks require a separate setup step. Tenon backs up `~/.zshrc` before adding its configuration. **Configured terminals keep checking commands even when you pause protection for a volume or quit Tenon.** Commands run through `sudo`, absolute paths, or scripts can bypass these checks.

> **If an erase dialog stays open, click Cancel immediately.** Forced operations can bypass Tenon. It cannot prevent physical disconnection, power loss, or accidental file deletion. Keep an independent backup of important data.

[Usage and permissions](Docs/English.md) · [Protection limits and test results (中文)](Docs/Protection.md) · [Interface design (中文)](Design.md)

## Build and test

Run this command from the project root with **Swift 6**. The build has no third-party dependencies.

```sh
Scripts/build.sh release
```

You’ll find the app at `dist/release/Tenon.app`. Follow the [installation steps](#install-and-open-tenon) above. After rebuilding, you may need to grant access again for dialog protection.

<details>
<summary>Run tests and configure a release</summary>

The tests require Python 3. Build the app first, then run these commands.

```sh
Scripts/test.sh
python3 Scripts/test-images.py --bundle dist/release/Tenon.app
python3 Scripts/test-terminal.py dist/release/Tenon.app
```

Disk tests use temporary APFS images. Terminal tests use mock commands. Never test erasure, partitioning, or forced unmounts on a drive containing real data.

[Development and testing](Docs/English.md#development-and-testing) · [Publisher settings](Docs/English.md#publisher-settings)

</details>

## Licensing

Tenon is dual-licensed. Unless a file says otherwise, choose one of the following.

- **[GNU GPL v3 only](LICENSE)** (`GPL-3.0-only`) permits commercial use. Distribution must comply with the GPL, including any applicable requirements to provide corresponding source code.
- **[Commercial license](COMMERCIAL.md)** for closed-source integration or distribution when the GPL terms do not fit. Obtain a written agreement before using this option.

Contact [shy3130@qq.com](mailto:shy3130@qq.com) about licensing or contributor agreements. See [NOTICE](NOTICE) for copyright and third-party materials.

## Contributing

Before submitting your first pull request, read the [contribution guide](CONTRIBUTING.md) and the [Contributor License Agreement](CLA.md), and reply in the PR comments as prompted to sign it (allowing the project to include your contribution and relicense or commercially license it in the future). Every commit must include your `Signed-off-by` line via `git commit -s`.

## Community

This open-source project links to and recognizes the [LINUX DO](https://linux.do/) community.
