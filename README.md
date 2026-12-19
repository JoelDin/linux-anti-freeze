# linux-anti-freeze

Stop your Linux desktop from freezing solid when it runs out of RAM.

When memory runs low, this setup kills **the one app or terminal window that is eating it** and keeps the rest of your session alive. It uses only what your system already has: **systemd-oomd** and the kernel's **Magic SysRq** keys. Nothing to install.

## Why

On a busy machine (a browser with lots of tabs, several terminals running heavy CLI tools, a few Docker containers), running out of RAM often doesn't end with something getting killed. It ends with the whole desktop frozen, no logs, and a hard reset.

systemd-oomd is supposed to prevent that, but with the default settings it often does nothing:

- **It only watches `app.slice`.** Compositors and window managers that don't launch apps in their own systemd scopes (Hyprland, Sway, i3, …) leave your apps in the login `session-N.scope`, or in scopes such as `kitty-*.scope` that sit outside `app.slice`.
- **It doesn't watch swap.**
- **It waits for 80 % memory pressure for 20 s.** By then the desktop is already unresponsive.

## What it does

| File | Effect |
|---|---|
| `/etc/systemd/oomd.conf.d/50-anti-freeze.conf` | Reacts sooner: 50 % memory pressure for 10 s, or swap 80 % full |
| `/etc/systemd/system/user@.service.d/50-oomd-pressure.conf` | Watches **everything** in your user session, not just `app.slice` |
| `/etc/systemd/system/-.slice.d/50-oomd-swap.conf` | When swap fills up, kills whatever uses the most of it (Docker containers included) |
| `/etc/systemd/system/session-.scope.d/50-oomd-omit.conf` | **Never** kills the login session itself (your compositor, bar, tray…) |
| `/etc/sysctl.d/90-sysrq.conf` | Enables the Magic SysRq emergency keys |

oomd kills a whole cgroup. Terminals like kitty put each window in its own scope, so a runaway process takes down one terminal window, not your session.

## Install

```sh
git clone https://github.com/JoelDin/linux-anti-freeze
cd linux-anti-freeze
sudo bash install.sh
```

Then log out and back in (or reboot) so the running session gets the "never kill" flag.

- Check that it's active: `oomctl`
- See what it killed: `journalctl -u systemd-oomd`
- Change the thresholds: `sudo PRESSURE_LIMIT=40% PRESSURE_DURATION=15s SWAP_LIMIT=90% bash install.sh`
- Uninstall: `sudo bash uninstall.sh`

**Requirements:** systemd 248 or newer with `systemd-oomd` (Fedora ships and enables it; the installer enables it elsewhere), and some swap (zram is fine).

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
