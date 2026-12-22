# Slurm Jobs for Omarchy

Your Slurm jobs in the Omarchy bar. The widget shows how many are running and pending, a click opens the list, and you get a notification when a job finishes or fails.

![The job list open under the bar, with running, pending and finished jobs](preview.png)

It runs `squeue` and `sacct` on the cluster over ssh, for your own user only. Nothing is installed on the cluster, and the widget never submits, changes or cancels a job.

## Install

```bash
omarchy plugin add https://github.com/unsound-mint/omarchy-slurm.git --enable
```

Then open the widget's settings and enter the cluster. `ssh <cluster> squeue --me` has to work without asking for a password, so set up a key and an entry in `~/.ssh/config` first.

## Requirements

On the laptop it uses `ssh`, `ip` and `wl-copy`, which come with Omarchy. On the cluster it needs `squeue`, and `sacct` for finished jobs and notifications.

## Settings

| Setting | Meaning |
| --- | --- |
| `host` | The cluster: a name from `~/.ssh/config`, or `user@host` |
| `label` | Name shown in the list and notifications. The host if empty |
| `networkInterface` | For clusters behind a VPN: the VPN's network interface, such as `tun0`. While it is missing the widget does not try to connect |
| `refreshIntervalSec` | Seconds between refreshes, 120 by default |
| `notifications` | Notify when a job finishes or fails |

## Notifications

They come from `sacct`, so a job that ended while the laptop was asleep or offline is still reported afterwards, up to three days back. Cancelled jobs are not reported. When more than three jobs ended since the last refresh, you get one summary. The cluster needs Slurm accounting for this; without it the job list still works.

## Remove

```bash
omarchy plugin remove unsound-mint.slurm
```

It leaves one small file per cluster in `~/.local/state/omarchy/`, named `slurm-reported-<host>.json`.

## License

MIT
