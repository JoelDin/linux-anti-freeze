# linux-anti-freeze

Stop your Linux desktop from freezing solid when it runs out of RAM.

When memory runs low, this setup kills **the one app or terminal window that is eating it** and keeps the rest of your session alive. It uses only what your system already has: **systemd-oomd** and the kernel's **Magic SysRq** keys. There is no extra daemon to install.

## Why

On a busy machine (a browser with lots of tabs, several terminals running heavy CLI tools, a few Docker containers), running out of RAM often doesn't end with something getting killed. It ends with the whole desktop frozen, no logs, and a hard reset.

systemd-oomd is supposed to prevent that, but with the default settings it often does nothing:

- **It only watches `app.slice`.** Compositors and window managers that don't launch apps in their own systemd scopes (Hyprland, Sway, i3, …) leave your apps in the login `session-N.scope`, or in scopes such as `kitty-*.scope` that sit outside `app.slice`.
- **It doesn't watch swap.**
- **It waits for 80 % memory pressure for 20 s.** By then the desktop is often already unresponsive.

## Two profiles

| | `safe` (default) | `performance` |
|---|---|---|
| **Goal** | Never freeze, even if apps get closed early | Run as much as possible at once, close apps only as a last resort |
| **Kills on low memory** | RAM **and** swap both over 80 % | RAM **and** swap both over 90 % |
| **Kills on memory pressure** | 50 % for 10 s | 60 % for 20 s |
| **zram swap** | Distro default | As big as your RAM, compressed with zstd |
| **Kernel swap tuning** | Distro default | Tuned for zram |
| **RAM reserved for the desktop** | No | 8 % |
| **Login session protected from oomd** | Yes | Yes |
| **SysRq emergency keys** | Yes | Yes |

**Which one?** Start with `performance` if you use zram and often work close to the limit (IDE, browser, containers, AI tools). Use `safe` if your swap is on disk, or if you would rather lose an app early than notice any slowdown.

## Install

```sh
git clone https://github.com/JoelDin/linux-anti-freeze
cd linux-anti-freeze
sudo bash install.sh safe          # or: performance
```

Then log out and back in (or reboot): the "never kill" flag and the RAM reserved for the desktop only reach new login sessions. Everything else applies right away, although zram waits for a reboot if there isn't enough free RAM to rebuild it.

**To switch profile**, run the installer again with the other name. Going from `performance` to `safe` needs a reboot to restore the default kernel values.

**Requirements:** systemd 248 or newer with `systemd-oomd` (Fedora ships and enables it; the installer enables it elsewhere), and some swap. The zram part of `performance` needs [zram-generator](https://github.com/systemd/zram-generator) (Fedora has it by default). Without it, the installer skips the zram and kernel tuning and applies the rest.

## How it works

### 1. When something gets killed

systemd-oomd has two independent triggers, and this project configures both:

- **Memory is running out.** RAM *and* swap are both above the limit. Full swap alone, with free RAM, kills nothing. oomd picks the cgroup using the most swap, Docker containers included.
- **Memory pressure.** This is the share of time your programs spend stalled waiting for memory (`/proc/pressure/memory`). It is what a freeze feels like, and it can happen before swap is full. oomd picks the cgroup reclaiming the most memory inside your user session.

`performance` raises both limits. A short spike, such as a compile or a browser restoring its tabs, has 20 s to pass instead of 10.

oomd kills a whole cgroup. Terminals like kitty put each window in its own scope, so a runaway process takes down one terminal window, not your session.

### 2. More usable memory with zram (`performance`)

zram is swap that lives in RAM, compressed. Nothing goes to disk, so it is fast. Its size is the amount of *uncompressed* data it can hold, and it only takes up RAM as it fills.

- **`zram-size = ram`**: Fedora caps zram at 8 GB. This removes the cap.
- **`compression-algorithm = zstd`**: usually compresses better than the default `lzo-rle`, for a bit more CPU. More data fits in the same RAM.

For example, 12 GB of swapped data at a 2.5:1 ratio takes about 4.8 GB of RAM. The real ratio depends on your data; check yours with `zramctl` (`DATA` divided by `TOTAL`).

### 3. Kernel tuning for zram (`performance`)

The usual defaults assume that swap is a slow disk.

| Setting | Value | Why |
|---|---|---|
| `vm.swappiness` | 100 | Treats swapping idle app memory and dropping file cache as equally cheap. The default is 60, and some `tuned` profiles set 10, which delays the use of zram |
| `vm.page-cluster` | 0 | Reads one page at a time from swap. Reading ahead helps disks, not RAM |
| `vm.watermark_scale_factor` | 125 | Starts freeing memory in the background earlier, so apps stall less |
| `vm.watermark_boost_factor` | 0 | Avoids extra reclaim bursts when memory gets fragmented |

Don't use these values with swap on disk.

### 4. Protecting the desktop

- **Both profiles:** the login session (`session-N.scope`: compositor, bar, tray…) is marked `ManagedOOMPreference=omit`, so oomd never picks it. The kernel's own OOM killer does not know about this flag.
- **`performance`:** `MemoryLow=8%` asks the kernel to take memory from everything else before touching that much of the login session. This keeps the pointer and windows responsive under heavy load. It is a preference, not a hard lock: apps can use that RAM while the desktop doesn't need it.

If your compositor launches apps inside the login session instead of in their own scopes, those apps are protected too, so oomd can't close them. Launch them with `systemd-run --user --scope <app>` or a launcher such as `uwsm app`.

### 5. Files it writes

| File | Profile | Effect |
|---|---|---|
| `/etc/systemd/oomd.conf.d/50-anti-freeze.conf` | both | Kill thresholds |
| `/etc/systemd/system/user@.service.d/50-oomd-pressure.conf` | both | Watches **everything** in your user session, not just `app.slice` |
| `/etc/systemd/system/-.slice.d/50-oomd-swap.conf` | both | Watches swap system-wide |
| `/etc/systemd/system/session-.scope.d/50-oomd-omit.conf` | both | Never kills the login session |
| `/etc/sysctl.d/90-sysrq.conf` | both | Enables the Magic SysRq keys |
| `/etc/systemd/zram-generator.conf.d/50-anti-freeze.conf` | performance | zram size and compression |
| `/etc/sysctl.d/90-anti-freeze-vm.conf` | performance | Kernel tuning for zram |
| `50-anti-freeze-reserve.conf` in `user.slice.d`, `user-.slice.d` and `session-.scope.d` (under `/etc/systemd/system`) | performance | RAM reserved for the desktop; every parent cgroup needs it too |

## Customize

Any value can be overridden when you install:

```sh
sudo SWAP_LIMIT=95% PRESSURE_DURATION=30s bash install.sh performance
```

| Variable | `safe` | `performance` | Meaning |
|---|---|---|---|
| `SWAP_LIMIT` | 80% | 90% | RAM and swap usage that trigger a kill |
| `PRESSURE_LIMIT` | 50% | 60% | Memory pressure that triggers a kill |
| `PRESSURE_DURATION` | 10s | 20s | How long the pressure must last |
| `ZRAM_SIZE` | – | ram | zram size, e.g. `ram / 2` or `8192` (MB) |
| `DESKTOP_RESERVE` | – | 8% | RAM reserved for the login session |

- **Apps still get closed too early:** raise `SWAP_LIMIT` or `PRESSURE_DURATION` a little.
- **The desktop stutters before anything is closed:** lower `PRESSURE_LIMIT` or `PRESSURE_DURATION`, or use `safe`.

No setting creates more RAM: if what you are actively using doesn't fit, something has to close.

## Check that it works

```sh
oomctl                                         # limits and current usage
zramctl                                        # zram size and real compression
cat /proc/pressure/memory                      # current memory pressure
journalctl -u systemd-oomd | grep Killed       # what it closed, and why
```

## Uninstall

```sh
sudo bash uninstall.sh
```

Then reboot to restore the default zram and kernel values.

## Emergency keys

If the machine still locks up:

- **Alt + SysRq + F** runs the kernel OOM killer once.
- **Alt + SysRq + R E I S U B**, typed slowly, syncs the disks and reboots cleanly. This is much safer than holding the power button.

On many laptops SysRq is `Fn + PrtSc`.

## Optional: choose who dies first

The kernel OOM killer (and Alt + SysRq + F) picks the process with the highest OOM score. systemd gives your user background services (PipeWire, portals, keyring…) a +200 bonus, so they die before the real memory hog.

To make a heavy tool the preferred victim instead, source `oom-first.sh` from your `~/.zshrc` or `~/.bashrc` and wrap the tool:

```sh
source /path/to/linux-anti-freeze/oom-first.sh
alias mytool='oomfirst mytool'
```

`oomfirst` raises the command's `oom_score_adj` to 300 (set `OOMFIRST_ADJ` to change it). It needs no root, and child processes inherit it.

## Tested on

Fedora 42 (kernel 6.19), Hyprland, zram swap.

## License

[MIT](LICENSE)
