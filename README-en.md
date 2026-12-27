# Lalash Backup

[فارسی](README.md)

Scheduled backups of VPN panels, bots and any folder, sent to **Telegram, Discord or Gmail**. One Bash file, a simple menu, one command to install.

## Install

```bash
sudo LB_LANG=en bash -c "$(curl -fsSL https://raw.githubusercontent.com/lalash/lalash-backup/main/lalash-backup.sh)"
```

Later, open the menu with `lalash-backup`. The steps are: name, interval, panel, folders, platform and password. The first backup is sent right away, and the schedule is only switched on if it worked.

## What is supported

| Group | Items |
|---|---|
| Panels | PasarGuard, Marzban, Marzneshin, Rebecca, Remnawave, Hiddify, X-ui, S-ui, Walpanel, OvPanel, OvNode, Phantom |
| Bots | MirzaBot, HolderBot, MarzGozir, MarzHelp + Marzban |
| Logs | Marzban Logs, Marzneshin Logs |
| Custom | any file or folder |
| Databases | MySQL, MariaDB, PostgreSQL, TimescaleDB and SQLite, in Docker or on the host |
| Platforms | Telegram (chat, channel, group, topic), Discord, Gmail |

## Light and full backups

In PasarGuard, Marzban, Marzneshin and Rebecca, most of the database is hourly usage history (table `node_user_usages`). If that table exists, you are offered:

- 🟢 **Light backup:** users, traffic, expiry dates, admins, nodes and settings, without that history. Small and quick, so it can be sent every few minutes.
- 🔵 **Full backup:** everything, every few hours.

On a real panel with about 9,000 users, the light backup was about 8 MB and the full one about 300 MB. TimescaleDB stores this table differently, so there every backup is a full one.

## Why it is safer

- **The panel is not blocked:** the database is read without locking its tables.
- **No broken backups:** every archive is opened and tested before it is sent.
- **No overlap:** a backup never deletes the files of one that is still running.
- **You hear about failures:** an alert is sent, at most once an hour.
- **Every file has a caption:** kind of backup, contents, time and size.
- **The operating system is not upgraded:** only missing packages are installed.
- SQLite files are copied safely, even while the panel is writing.

## Open and restore

Open a single `.zip` directly. If there are parts (`.zip.001`, `.zip.002`, ...), put them in one folder and open `.zip.001` with **7-Zip**, or on Linux:

```bash
cat lalash_NAME.zip.0* > backup.zip && unzip backup.zip
```

Folders keep their original full path and database dumps are in `database/`. Back up the current state of the server before you restore.

```bash
mysql -u USER -p DATABASE < database/NAME.sql            # MySQL / MariaDB
psql -U USER -d EMPTY_DATABASE -f database/NAME.sql      # PostgreSQL
```

After a light backup is restored, the usage history table is empty.

## Commands

| Command | What it does |
|---|---|
| `lalash-backup` | open the menu |
| `lalash-backup status` | list the backups and their last result |
| `lalash-backup run NAME full` | back up now (`light` or `full`) |
| `lalash-backup run NAME full --test` | make and test a backup without sending it |
| `lalash-backup logs` | show the log |
| `lalash-backup remove NAME` | remove one backup |
| `lalash-backup update` | update the program |
| `lalash-backup uninstall` | remove everything |

Captions are Persian by default; install with `LB_LANG=en` for English. Times are in Asia/Tehran; change it with `LB_TZ`.

## Security

- The bot token and database password stay in `/etc/lalash-backup`, readable by root only.
- A backup contains the passwords and keys of your panel. Send it only to a private chat or channel, and set a password.
- The zip password keeps casual readers out, but it is not strong encryption.

## Credits

The menu and the installation steps are inspired by [Backuper](https://github.com/erfjab/Backuper). The code of this project was written from scratch and does not depend on it.

## License

[MIT](LICENSE)
