# Slurm Jobs for Omarchy

Your Slurm jobs in the Omarchy bar. The widget shows how many are running and pending, a click opens the list, and you get a notification when a job finishes or fails.

![The job list open under the bar, with running, pending and finished jobs](preview.png)

It runs `squeue` and `sacct` on the cluster over ssh, for your own user only. Nothing is installed on the cluster, and the widget never submits, changes or cancels a job.

## Install

```bash
omarchy plugin add https://github.com/unsound-mint/omarchy-slurm.git --enable
```

Run it in a terminal. It asks you to confirm and to pick a place on the bar.

Then check that this lists your jobs, or an empty queue, without asking for anything:

```bash
ssh <cluster> squeue --me
```

If it asks for a password, set up an ssh key first. If it asks whether to trust the host, answer yes once.

Now tell the widget which cluster to use:

```bash
omarchy bar set unsound-mint.slurm host <cluster>
```

The jobs appear a few seconds later. Right-click the icon to refresh at any time.

## Requirements

On the laptop it uses `ssh`, `ip` and `wl-copy`, which come with Omarchy. On the cluster it needs `squeue`, and `sacct` for finished jobs and notifications.

## Settings

Omarchy keeps widget settings in `~/.config/omarchy/shell.json` and has no window for them. Change one with `omarchy bar set unsound-mint.slurm <setting> <value>`, for example:

```bash
omarchy bar set unsound-mint.slurm notifications false
```

| Setting | Meaning |
| --- | --- |
| `host` | The cluster: a name from `~/.ssh/config`, or `user@host` |
| `label` | Name shown in the list and notifications. The host if empty |
| `networkInterface` | For clusters behind a VPN: the VPN's network interface, such as `tun0`. While it is missing the widget does not try to connect |
| `refreshIntervalSec` | Seconds between refreshes, 30 to 3600, 120 by default |
| `notifications` | Notify when a job finishes or fails |

## Notifications

They come from `sacct`, so a job that ended while the laptop was asleep or offline is still reported afterwards, up to three days back. Cancelled jobs are not reported. When more than three jobs ended since the last refresh, you get one summary. The cluster needs Slurm accounting for this; without it the job list still works.

## If it says it cannot reach the cluster

The icon is dimmed while there is no answer. Run `ssh -o BatchMode=yes <cluster> squeue --me`, which connects the way the widget does, and fix what it reports. The usual causes are a key that needs a passphrase, a host that ssh does not know yet, and a VPN that is down.

## Update

```bash
omarchy plugin update unsound-mint.slurm
omarchy restart shell
```

On Omarchy 4.6.3 the bar keeps running the old version until the shell restarts.

## Remove

```bash
omarchy plugin remove unsound-mint.slurm
```

It leaves one small file per cluster in `~/.local/state/omarchy/`, named `slurm-reported-<host>.json`.

## License

MIT
