# stats: usage analytics for heidy.tools

Usage numbers for every site under `heidy.tools`: traffic per subdomain, visitors and sign-ins,
without third-party trackers, cookies or per-user profiles. It's built on
[GoAccess](https://goaccess.io), which reads the nginx access logs the servers already write and
turns them into a password-protected HTML report.

| What | Where it comes from | Where you see it |
| --- | --- | --- |
| Requests, visitors, pages, status codes, referrers per subdomain | nginx access logs, read by GoAccess | `https://stats.heidy.tools` |
| Sign-ins to `ranges` and `decklist-pastimes` | the apps themselves, one log line per attempt | `journalctl` (step 5); ranges also on its Admin page |
| Sign-ins to other apps, roughly | login requests in the nginx log | GoAccess → *Requested Files* panel |

Nothing is added to the sites' pages, so nothing changes for visitors. GoAccess counts a
"unique visitor" as one IP + user agent per day, from data nginx already logs.

## What's in this repo

| File | Installed as | Purpose |
| --- | --- | --- |
| `nginx/log-format.conf` | pasted into `/etc/nginx/nginx.conf` by hand | log format with the site name first |
| `goaccess/heidy.conf` | `/etc/goaccess/heidy.conf` | GoAccess settings |
| `bin/goaccess-update` | `/usr/local/bin/goaccess-update` | adds new log lines, rewrites the report |
| `cron/goaccess` | `/etc/cron.d/goaccess` | runs the update every 10 minutes |
| `logrotate/goaccess-prerotate` | `/etc/logrotate.d/httpd-prerotate/goaccess` | runs the update just before each log rotation |
| `nginx/stats.conf` | `/etc/nginx/sites-available/<stats host>` | the report site, with a password |
| `install.sh` | not installed | installs everything above except the `nginx.conf` edit |

## Hosts

GoAccess runs on each VPS and reads that VPS's own logs, so each host gets its own report.

| Host | Sites | Report (needs a DNS A record) |
| --- | --- | --- |
| `144.202.49.22` | decklist-pastimes, wheel, analysis (pf-logger) | `stats.heidy.tools` |
| `155.138.236.191` (heidy-two) | ranges | `stats-two.heidy.tools` |

Do steps 0–4 on each host, with that host's report name.

The report is rebuilt by cron every 10 minutes as a static HTML file, so no extra process runs
between updates. That matters on the 1 GB box, which has filled its disk before. GoAccess's
stored data and report together stay in the low tens of MB (check with step 6).

---

## Step 0: Put this repo in /opt/stats

On the host, next to `/opt/ranges`. The folder belongs to your SSH user, so `git pull` needs
no sudo:

```bash
sudo install -d -o "$USER" -g "$USER" /opt/stats
git clone https://github.com/HerbertZm/stats.git /opt/stats
```

If the GitHub repo is private and the host has no access to it, copy it from this PC instead
(PowerShell; after the `install -d` above):

```powershell
scp -r D:\code\stats\* you@144.202.49.22:/opt/stats/
```

`/opt/stats` is only the source: `install.sh` copies each file to its place on the system. After
changing something here, push, then on the host:

```bash
cd /opt/stats && git pull && sudo sh install.sh <this host's report name>
```

## Step 1: Log the site name in nginx

The stock nginx log format has no host name, so traffic can't be split per subdomain.

Look at what's logged now:

```bash
grep -n 'access_log\|log_format' /etc/nginx/nginx.conf
grep -rn 'access_log' /etc/nginx/sites-enabled/ /etc/nginx/conf.d/
```

On a stock Ubuntu install the first command shows a single line in the `http { }` block,
`access_log /var/log/nginx/access.log;`, and the second shows nothing.

Back up `nginx.conf`, then replace that `access_log` line with the three lines from
`nginx/log-format.conf` (the `log_format` and the new `access_log`):

```bash
sudo cp /etc/nginx/nginx.conf /etc/nginx/nginx.conf.bak-$(date +%F)
cat /opt/stats/nginx/log-format.conf
sudo nano /etc/nginx/nginx.conf
```

`log_format` has to come before any `access_log` that names it, so keep the lines in that order,
inside `http { }` and above the `include` lines.

If the `grep` over `sites-enabled` found a site with its own `access_log` line, either delete that
line (the site then uses the shared log) or add the format name to it:
`access_log /var/log/nginx/<site>.access.log vhosts;`, and add that file after `"$LOG"` in
`bin/goaccess-update`.

Test and reload, then make a request and look at the newest lines:

```bash
sudo nginx -t && sudo systemctl reload nginx
curl -s -o /dev/null https://ranges.heidy.tools/   # any site on this host
tail -n 3 /var/log/nginx/access.log
```

New lines should start with the host name, for example
`ranges.heidy.tools 203.0.113.7 - - [10/Dec/2026:14:02:11 +0000] "GET / HTTP/2.0" 200 ...`.

## Step 2: DNS

Add an A record for the report name (`stats.heidy.tools` → `144.202.49.22`,
`stats-two.heidy.tools` → `155.138.236.191`). certbot in step 4 needs it.

## Step 3: Install

```bash
cd /opt/stats && sudo sh install.sh stats.heidy.tools
```

It installs GoAccess, creates a `goaccess` system user that can read the nginx logs (group `adm`)
and nothing else, copies the files from the table above, builds the first report, asks for a
user name and password for the report (stored hashed in `/etc/nginx/stats.htpasswd`), enables the
nginx site and reloads nginx. It refuses to run until step 1 is done.

It's safe to run again: it keeps an existing password, and once certbot has added TLS to the
nginx site it leaves that file alone.

## Step 4: TLS

```bash
sudo certbot --nginx -d stats.heidy.tools
```

Let certbot redirect HTTP to HTTPS. Sign in only after this, so the password only travels over
HTTPS. ufw needs nothing new: Nginx Full already allows 80 and 443.

Open `https://stats.heidy.tools` and use the **Virtual Hosts** panel for traffic per site. Click a
host there to filter the other panels to it.

## How history is kept

GoAccess stores its counts in `/var/lib/goaccess` and each run adds only the new lines. For each
log file it remembers the inode, how far it read and the timestamp of the last line, and skips
lines it has already counted. When logrotate starts a new `access.log`, GoAccess sees a new inode
and reads it from the top. Ubuntu's `/etc/logrotate.d/nginx` runs everything in
`/etc/logrotate.d/httpd-prerotate/` just before rotating, so the hook counts the old log's last
minutes first. History is kept for 400 days (`keep-last` in `goaccess/heidy.conf`); the raw logs
still rotate daily and keep 14 days, as before.

## Step 5: Sign-ins

Each app with a login writes one JSON line per sign-in attempt and sign-out to its own log
(journald), in the same shape:

```
{"evt":"auth","kind":"login_ok","ip":"203.0.113.7","at":"2026-12-10T14:02:11.512Z"}
```

`kind` is one of `login_ok`, `login_failed`, `login_locked` (refused by a lockout or rate limit)
and `logout`. A sign-out only counts if it ended a real session. No user names are logged.

| App | Host | Where the lines come from | Extra |
| --- | --- | --- | --- |
| `ranges` | heidy-two | `server/auth.ts` | also kept 90 days in SQLite; counts on the Admin page under **Sign-in activity** |
| `decklist-pastimes` | 144.202.49.22 | `src/app/login/actions.ts` (staff sign-in) | adds `"method":"password"` or `"magic_link"`; the audit table still records who signed in |

Count the last 7 days on a host (change the unit name per app):

```bash
sudo journalctl -u ranges --since -7d -o cat | grep '"evt":"auth"' | grep -o '"kind":"[a-z_]*"' | sort | uniq -c
sudo journalctl -u decklist-pastimes --since -7d -o cat | grep '"evt":"auth"' | grep -o '"kind":"[a-z_]*"' | sort | uniq -c
```

journald keeps these as long as its own size limit allows (often weeks to months). For a quick
look at what that is on a host: `journalctl --disk-usage`.

To add another app, write the same line from its login and logout handlers: see
`logAuthEvent` in `decklist-pastimes/src/server/auth/auth-events.ts` or `recordAuthEvent` in
`ranges/server/auth.ts`. Until then GoAccess gives a rough count: open *Requested Files* and look
for the app's login URL.

## Step 6: Checking on it

```bash
du -sh /var/lib/goaccess /var/www/stats                # stored data and report
ls -l --time-style=+%H:%M /var/www/stats/index.html    # updated within the last 10 minutes?
grep goaccess /var/log/syslog | tail -n 5              # cron runs
df -h /
```

To start the history over: `sudo rm -rf /var/lib/goaccess/*`, then
`sudo -u goaccess /usr/local/bin/goaccess-update`.

---

## Adding a new subdomain

On the host that serves it:

1. Add the site's nginx server block as usual, **without** its own `access_log` line, so it goes
   to the shared log in the `vhosts` format. (If it needs its own log file, use
   `access_log /var/log/nginx/<site>.access.log vhosts;`, add that file after `"$LOG"` in
   `bin/goaccess-update`, push, then `git pull` and rerun `install.sh` on the host.)
2. `sudo nginx -t && sudo systemctl reload nginx`, then `sudo certbot --nginx -d <site>.heidy.tools`.
3. Nothing to change here. The new host shows up in **Virtual Hosts** after its first requests
   and the next 10-minute update.
4. If the app has a login, add the `{"evt":"auth",...}` lines from step 5.

If the site goes on a new VPS, do steps 0–4 there with its own report name.

## The history from before step 1

Logs written before the format change have no host name, so they aren't in the stored data. To
see them once, as a separate report with all sites mixed together:

```bash
sudo sh -c 'zcat -f $(ls -1v /var/log/nginx/access.log.*.gz | tac) /var/log/nginx/access.log.1' \
  | sudo -u goaccess goaccess - --log-format=COMBINED --ignore-crawlers --no-progress \
      -o /var/www/stats/before.html
```

It's then at `https://stats.heidy.tools/before.html`. Delete it once the old logs have rotated
away (14 days after the change).

## Alternatives and later additions

- **Live report.** `goaccess --real-time-html` keeps a process running and pushes updates over a
  WebSocket, which needs a second nginx `location` for the socket. Worth it only if you watch the
  numbers live; the cron report is lighter.
- **One report for both hosts.** Copy heidy-two's log to the other host (rsync over SSH) and give
  both files to GoAccess. More moving parts than two links, so not set up here.
- **Umami** (self-hosted, cookieless page analytics) adds page views, screen sizes and simple
  custom events through a small script tag. It needs Node plus PostgreSQL or MySQL, so put it on
  heidy-two, not on the 1 GB box.
- **Uptime Kuma** for uptime checks and alerts. Point it at `https://ranges.heidy.tools/api/health`
  and each site's home page. It uses about 100–150 MB of RAM; again better on heidy-two.
