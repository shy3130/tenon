# Tenon user guide

[Project home](../README.en.md) · [简体中文](Guide.md) · [Test results and limitations (中文)](Protection.md)

## Menu bar and drives

Click the drive icon to see protection status, open a drive in Finder, or eject it once. Right-click or Control-click for **Settings…**, **Manage Drives…**, **History…**, **About Tenon**, **Check for Updates…**, and **Quit Tenon…**. Closing Settings leaves Tenon running.

The panel shows used space, capacity, and percent used for visible local volumes. Hover over a usage bar to see available space. Internal drives and external drives you haven’t added have information-only cards. Space readings refresh every 30 seconds while the panel is open. Hidden volumes, disk images, and network drives are excluded from space readings.

Tenon subtracts available space from the total capacity reported by macOS. [APFS volumes](https://support.apple.com/guide/disk-utility/add-delete-or-erase-apfs-volumes-dskua9e6a110/mac) marked **Shared** draw space from the same container. Adding their capacities or usage figures can double count space.

- **A checkmark** means at least one connected volume has eject protection. Check the individual card for the drive you care about. A rejected eject request makes the icon show an exclamation mark for five seconds.
- **Add a volume** under **Settings → Drives → Other drives**. Click **Protect**. Tenon tracks the volume’s unique identifier (UUID) across renames, port changes, and reconnections. Reformatting can change it, so check whether you need to add the volume again.
- **Eject Once…** requests ejection of the entire physical drive. Save your work on every volume first. Pause other protected volumes on that drive, then use **Eject Once…** on the remaining one. Wait for macOS to finish before unplugging.
- **Pause 10 Minutes** temporarily suspends eject and dialog protection for one volume. Unmounting, disconnecting, or restarting Tenon ends the pause early. Terminal checks remain active if configured. Select **Resume** to end the pause yourself.
- **Turn Off…** stays in effect across restarts and reconnections. You can remove a drive from the list when it is offline or protection is off.

Enable **Launch at login** under **General**. You can check the login item in macOS System Settings. Eject and dialog protection require Tenon to be running. Configured Terminal checks can still work after the app quits.

## Language and updates

**Settings → General → Language** offers **System Default**, **简体中文**, and **English**. Changes take effect immediately. Tenon selects the first Chinese or English entry in your preferred languages and falls back to English. System dialogs and drive names keep their original language.

**About Tenon** shows the version, licensing documents, and contact address. **Check for Updates** stays visible in About and in the context menu. It is disabled without a publisher-provided HTTPS feed. Checks are manual. A newer version offers a link to its release page. Tenon does not scan local packages or automatically download or install the app.

## Finder and Disk Utility

1. Enable **Finder erase protection** under **General** or **Disk Utility protection** under **Protection**. If you see **Access unavailable**, choose **Access Options → Request Access…**. This permission lets Tenon control other apps.
2. In **System Settings → Privacy & Security**, use **Device Control & Data Access** on macOS 27 or **Accessibility** on earlier systems. Allow the installed copy of Tenon.
3. Return to Tenon. The permission controls on both pages disappear once macOS grants access. **On** means Tenon recognizes a protected target. **Standby** means there are no current targets. **If an erase dialog remains open, click Cancel immediately.**

If the switch is on but access is still unavailable after an update, check that you are running the newly installed copy. An ad hoc build may still have an old permission record. Choose **Access Options → Reset Access…**, confirm, then allow Tenon again in System Settings. This clears only Tenon’s Accessibility permission for your account.

Tenon checks recognized Simplified Chinese and English dialogs in Finder and Disk Utility. It only tries to click Cancel after checking the target. For a restore, the destination determines whether Tenon intervenes. A cancellation request in History cannot prove the dialog closed. Eject protection works independently of this permission.

## Enhanced Protection

The main switch and its four options are on by default. Turning off the main switch preserves the individual choices. It leaves eject protection and the separate Finder switch alone.

- **Disk Utility protection** tries to cancel recognized erase, partition, delete-volume, and restore dialogs for protected destinations. It requires the permission described above.
- **Terminal safeguards** require `~/Applications/Tenon.app`. Select **Set Up… → Back Up and Enable**. Tenon backs up `~/.zshrc` before appending a marked block. Open a new interactive zsh session. Selected risky commands affecting any drive require a four-digit confirmation code. An empty or incorrect answer cancels the command. Scripts, explicit paths, `sudo`, other shells, and existing aliases or functions can bypass checks.
- **Touch ID verification** uses macOS authentication before pausing, turning off protection, removing a drive, disabling launch at login, clearing the log, or quitting normally. macOS may offer other methods. Eject Once uses a confirmation dialog. Force Quit, logout, and shutdown can bypass verification.
- **Safety log** stores up to 100 events locally in `~/Library/Application Support/Tenon/events.json`. Entries include time, source, operation, target, and outcome. Full command lines are omitted. History also shows the last 12 messages for the current session. Turning off logging preserves existing entries. Use **Clear…** to remove them.

To remove Terminal integration, delete the block from `# >>> Tenon >>>` through `# <<< Tenon <<<` in `~/.zshrc` and open a new shell. Before uninstalling, remove this block, turn off launch at login, quit Tenon, and move the app to the Trash.

## Development and testing

Follow [Build and test](../README.en.md#build-and-test) for the release build and automated tests. A Swift 6 toolchain is required. The disk tests use temporary APFS images with random names and verified identities. Terminal tests use mock programs in an isolated executable search path.

- For a read-only check after building the test tools, run `.build/debug/AnchorProbe <volume-UUID>`. This reports the protection decision without ejecting the drive.
- For previews, run `Scripts/build.sh debug` followed by `dist/debug/Tenon.app/Contents/MacOS/Tenon --preview`. It uses temporary settings, simulated switches, and local drive metadata. Check drive names before sharing screenshots from `.build/`.
- `Sources/AnchorCore` contains disk policy and dialog matching. `Sources/Tenon` hosts the menu bar, settings, permissions, and authentication. `Sources/TenonCheck` and `Resources/tenon.zsh` provide Terminal checks. The release app excludes `Sources/AnchorProbe`.

## Publisher settings

Keep the bundle identifier and signing identity consistent across releases. Set `TENON_SIGN_IDENTITY` to a Developer ID Application identity with its private key in your keychain. The script signs both the helper and the app. It defaults to ad hoc signing when the variable is unset and fails if a specified identity is unavailable. Apple notarization is a separate step.

```sh
TENON_SIGN_IDENTITY="Developer ID Application: Example (TEAMID)" Scripts/build.sh release
```

Host the release page and version manifest on the same HTTPS origin. Replace the example address below with your own endpoint. The build script embeds it before signing.

```sh
TENON_UPDATE_FEED_URL=https://updates.example.org/tenon.json Scripts/build.sh release
```

Publish the release page first, then update the manifest. A Git push alone does not publish a new version.

```json
{
  "bundleIdentifier": "local.shy.DiskAnchor",
  "version": "1.6.2",
  "build": 10,
  "url": "https://updates.example.org/tenon/releases/1.6.2"
}
```

The bundle identifier must match. Tenon compares three numeric version components, then the positive build number for equal versions. It rejects redirects and manifests over 64 KiB. Checks send no drive information, logs, or installed version number. Old local folder and custom feed preferences are cleared on upgrade.

See [Licensing](../README.en.md#licensing) for the GPL and commercial options.
