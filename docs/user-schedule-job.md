# User schedule jobs with systemd

A scheduled job for your own user on Linux, without root, cron or `sudo`. It covers the whole life cycle: create,
register, test, enable, disable and remove.

A user schedule is two unit files in `~/.config/systemd/user/`:

| File            | Role                                                                                           |
|-----------------|------------------------------------------------------------------------------------------------|
| `hello.service` | **What** to run. Has no `[Install]` section, so it is `static`: only the timer starts it.      |
| `hello.timer`   | **When** to run it. This is the unit you enable, disable, start and stop.                      |

The timer triggers the service with the same name (`hello.timer` → `hello.service`).

Every command below uses `systemctl --user` as your own user. Never prefix it with `sudo`: `sudo systemctl --user`
talks to root's user manager, not yours.

## 1. Create the job

The script that does the work:

```shell
mkdir -p ~/.local/bin
cat > ~/.local/bin/hello.sh <<'EOF'
#!/bin/sh
echo "Hello world at $(date)"
EOF
chmod +x ~/.local/bin/hello.sh
```

The service, `~/.config/systemd/user/hello.service`:

```ini
[Unit]
Description=Hello world job

[Service]
Type=oneshot
ExecStart=%h/.local/bin/hello.sh
```

- `Type=oneshot`: the service runs once and exits. It shows `inactive (dead)` between runs, which is normal.
- `%h` expands to your home directory. systemd does not expand `~` or `$HOME` in `ExecStart`.
- Output goes to the journal, so `echo` lines show up in `journalctl`.

The timer, `~/.config/systemd/user/hello.timer`:

```ini
[Unit]
Description=Mon-Fri, random time 11:30-12:30

[Timer]
OnCalendar=Mon..Fri 11:30
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
```

- `OnCalendar` sets the schedule. Check an expression with `systemd-analyze calendar "Mon..Fri 11:30"`, which prints
  the next trigger time. Other examples: `daily`, `hourly`, `*-*-* 08:00`, `Sat,Sun 10:00`.
- `RandomizedDelaySec=1h` adds a random 0 to 60 minute delay to each trigger, which gives the 11:30-12:30 window.
- `Persistent=true` runs a missed trigger at the next start, for example when the machine was off at 11:30.
- `WantedBy=timers.target` is what `enable` links to. Without an `[Install]` section the timer cannot be enabled.

## 2. Register it

systemd does not watch the folder. Reload after creating or editing any unit file:

```shell
systemctl --user daemon-reload
```

Check that both units load and the calendar is valid:

```shell
systemctl --user status hello.service hello.timer
systemd-analyze --user verify ~/.config/systemd/user/hello.*
```

## 3. Test it

Run the service once by hand, without waiting for the timer:

```shell
systemctl --user start hello.service
journalctl --user -u hello.service -n 20 --no-pager
```

The journal should end with `Hello world at ...` and `Finished hello.service`.

## 4. Enable the schedule

```shell
systemctl --user enable --now hello.timer
```

`enable` and `start` are two separate switches, and `--now` flips both:

| Command            | Effect                                                        | Survives logout/reboot |
|--------------------|---------------------------------------------------------------|------------------------|
| `enable`           | Links the timer into `timers.target`, so it starts at login.  | yes                    |
| `start`            | Starts the timer in the running session.                      | no                     |
| `enable --now`     | Both.                                                         | yes                    |

Check that it is scheduled:

```shell
systemctl --user list-timers --all    # NEXT shows the next run, LAST the previous one
systemctl --user status hello.timer   # Loaded: ...; enabled  /  Active: active (waiting)
```

### Run without being logged in

By default your user manager, and with it every user timer, stops when your last session ends. On a server where you
log in now and then, keep it running:

```shell
loginctl enable-linger "$USER"
loginctl show-user "$USER" -p Linger   # Linger=yes
```

Undo it with `loginctl disable-linger "$USER"`.

## 5. Edit the schedule

Edit the unit file, then reload and restart the timer so it computes the new next run:

```shell
systemctl --user daemon-reload
systemctl --user restart hello.timer
systemctl --user list-timers hello.timer
```

`restart` also starts a timer that was stopped. Don't run it on a timer you want to keep off.

To override settings without touching the original file, use a drop-in. It is saved to
`~/.config/systemd/user/hello.timer.d/override.conf`:

```shell
systemctl --user edit hello.timer
```

## 6. Disable it

```shell
systemctl --user disable --now hello.timer
```

Always pass `--now`. Plain `disable` only removes the login link. A timer that is already running keeps firing until
it is stopped, and `status` then shows `disabled` and `active (waiting)` at the same time.

Check that it is fully off:

```shell
systemctl --user is-enabled hello.timer   # disabled
systemctl --user is-active hello.timer    # inactive
systemctl --user list-timers --all        # hello.timer is gone, or NEXT shows "-"
```

Ignore `preset: enabled` in the status output. It is only the distribution's default for new units and has no effect
on whether the timer runs.

To turn it back on, run `systemctl --user enable --now hello.timer`.

### Block every start

`mask` does not work for units in `~/.config/systemd/user/`, because the mask symlink would have to replace the unit
file itself. Block the service with a drop-in instead:

```shell
systemctl --user edit hello.service
```

```ini
[Unit]
ConditionPathExists=/nonexistent
```

Any start, by the timer or by hand, is now skipped and logged as `condition failed`. Undo it with
`systemctl --user revert hello.service`.

## 7. Find out what started a job

When a job runs although you expected it not to, read the journal first:

```shell
journalctl --user -u hello.timer --no-pager     # when the timer was started, stopped or restarted
journalctl --user -u hello.service --since "-7d" --no-pager | grep -E "Starting|Finished"   # every run
systemctl --user show hello.service -p TriggeredBy -p WantedBy
systemctl --user list-dependencies --reverse hello.timer
```

A `Stopped` and `Started` pair in the same second means someone ran `restart`, `reenable --now` or a setup script
that does so. The timer was running again from that moment on.

## 8. Remove it

Stop and unlink the timer first, then delete the files and reload:

```shell
systemctl --user disable --now hello.timer
systemctl --user stop hello.service
rm -f  ~/.config/systemd/user/hello.timer ~/.config/systemd/user/hello.service
rm -rf ~/.config/systemd/user/hello.timer.d ~/.config/systemd/user/hello.service.d
rm -f  ~/.local/bin/hello.sh
systemctl --user daemon-reload
systemctl --user reset-failed
```

`reset-failed` clears a unit that is still listed because its last run failed.

Check that nothing is left:

```shell
systemctl --user list-timers --all | grep hello     # no output
systemctl --user status hello.timer                 # Unit hello.timer could not be found.
find ~/.config/systemd/user -name 'hello*'          # no output
```

If lingering was only enabled for this job, turn it off with `loginctl disable-linger "$USER"`.

## Command reference

| Goal                      | Command                                                     |
|---------------------------|-------------------------------------------------------------|
| Load new or edited units  | `systemctl --user daemon-reload`                            |
| Run once now              | `systemctl --user start hello.service`                      |
| Schedule it               | `systemctl --user enable --now hello.timer`                 |
| Show schedules            | `systemctl --user list-timers --all`                        |
| Show output               | `journalctl --user -u hello.service`                        |
| Pause it                  | `systemctl --user disable --now hello.timer`                |
| Test a calendar           | `systemd-analyze calendar "Mon..Fri 11:30"`                 |
| Keep running after logout | `loginctl enable-linger "$USER"`                            |
| Remove it                 | disable `--now`, delete the files, `daemon-reload`          |