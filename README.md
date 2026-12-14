<h1 align="center">FanBar</h1>

<p align="center">
  Fan control and temperatures in the menu bar, for Apple Silicon Macs.
</p>

<p align="center">
  <img src="docs/manual-dark.png" width="330" alt="Manual mode, dark">
  &nbsp;&nbsp;
  <img src="docs/auto-light.png" width="330" alt="Automatic mode, light">
</p>

> [!WARNING]
> FanBar writes to your Mac's System Management Controller (SMC). It only ever changes the fan mode and
> target speed, and always within the minimum and maximum the SMC itself reports. Still, use it at your own risk.

## Features

- **CPU temperature in the menu bar:** the hottest P- or E-core sensor.
- **Live fan readout:** RPM per fan, its min–max range, and whether macOS or FanBar is in control.
- **Auto / Manual switch,** a 0–100 % slider and 25 / 50 / 75 / Max presets. The percentage is of each
  fan's own range: 0 % is the fan's minimum RPM, not off, and 100 % is its maximum.
- **Grouped temperatures:** CPU (P), CPU (E), GPU, battery, surface and airflow. Each tile shows the hottest
  sensor in its group.
- **Open at login.**
- **`smcfan`,** a standalone command line tool that does the actual work.

## How it works

FanBar has two parts.

**`smcfan`** is a small C program that talks to the `AppleSMC` driver through IOKit.

- **Fans:** it reads the fan count (`FNum`) and, for each fan, the actual speed (`F<n>Ac`), target (`F<n>Tg`),
  limits (`F<n>Mn`, `F<n>Mx`) and mode (`F<n>Md`).
- **Taking control:** it sets the mode to forced (`F<n>Md = 1`) and writes a target clamped to the fan's
  limits. To hand control back, it sets the mode to `0`.
- **Temperatures:** it walks the SMC's key index and keeps every `T*` sensor that reads between 10 and
  125 °C, then groups them by the key's second letter (`Tp` CPU (P), `Te` CPU (E), `Tg` GPU,
  `TB` battery, `Ts` surface, `Ta` airflow). Keys with no settled meaning are left out of the summary,
  because they mix real sensors with fan-curve setpoints.
- **Nothing is hardcoded per model:** fan count, limits and sensors are all read at runtime.

**FanBar.app** is a SwiftUI and AppKit menu bar app.

- **Reading:** it runs `smcfan status` every 10 seconds, or every 2 seconds while the panel is open,
  and renders the result.
- **Changing speed:** it runs `sudo -n /usr/local/libexec/smcfan pct <n>` (or `auto`) and waits for the
  SMC to report the new mode and target before it clears the spinner.

### Why it needs sudo

Reading the SMC works as a normal user; writing needs root. Instead of running the app as root,
`install-helper.sh` sets up a narrow exception:

1. It copies `smcfan` to `/usr/local/libexec/smcfan`, owned by root, so it can't be changed without
   admin rights.
2. It adds `/etc/sudoers.d/fanbar`, which lets your user run exactly `smcfan max`, `smcfan auto` and
   `smcfan pct <n>` without a password, and nothing else.

## Requirements

- **An Apple Silicon Mac with fans.** MacBook Airs have none.
- **Tested on:** a MacBook Pro (16-inch, 2023, `Mac14,6`) running macOS 26.5. Other Apple Silicon Macs
  with fans should work because everything is read at runtime, but they're untested.
- **Not supported:** Intel Macs. Their SMC encodes these values differently.
- **macOS 13 Ventura or later.**
- **Xcode Command Line Tools** to build (`xcode-select --install`).

## Build and install

Clone the repository, then:

```sh
./build.sh                         # builds build/FanBar.app and build/smcfan
sudo ./install-helper.sh install   # installs the helper and the sudoers rule
ditto build/FanBar.app /Applications/FanBar.app
open /Applications/FanBar.app
```

After rebuilding `smcfan`, run `sudo ./install-helper.sh install` again to replace the installed copy.

> [!IMPORTANT]
> Quitting FanBar does not hand the fans back to macOS. If you set a manual speed, switch back to
> **Auto** before you quit, or run `sudo /usr/local/libexec/smcfan auto`.

## Command line

`smcfan` works on its own, too:

```
smcfan status        fans and temperatures (no root needed)
smcfan temps         temperature sensors, grouped
smcfan temps all     every individual sensor
smcfan max           force all fans to maximum
smcfan auto          hand control back to macOS
smcfan pct <0-100>   force all fans to a percentage of their range
smcfan set <rpm>     force all fans to an explicit RPM (clamped to the fan's limits)
```

Writing commands need root: `sudo /usr/local/libexec/smcfan max`.

## Uninstall

```sh
sudo ./install-helper.sh uninstall   # restores automatic fan control, removes the helper and sudoers rule
rm -rf /Applications/FanBar.app
```

## Project layout

```
Sources/smcfan/smcfan.c              SMC access: reading fans and sensors, writing fan mode and target
Sources/FanBar/FanBarApp.swift       entry point, menu bar item and polling
Sources/FanBar/FanModel.swift        state, and applying settings through the helper
Sources/FanBar/Helper.swift          runs smcfan
Sources/FanBar/StatusParser.swift    parses `smcfan status` output
Sources/FanBar/PanelView.swift       the panel
Sources/FanBar/FanRow.swift          one fan's row and its spinning icon
install-helper.sh                    installs or removes the root helper and sudoers rule
```

## License

[MIT](LICENSE)
