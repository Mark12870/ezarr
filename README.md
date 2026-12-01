# ezarr

## Source

This project is based on [Luctia/ezarr](https://github.com/Luctia/ezarr) — a project that aims to make it as easy as possible to set up an entire Servarr/Jackett/BitTorrent/Usenet/Plex/Jellyfin media center stack using Docker.

## Server configuration

Host-level config for the Ubuntu server (systemd units etc.) lives in [`server/`](server/README.md). Containers are updated automatically every day by the `ezarr-update` systemd timer.

## Audio language preference

[Recyclarr](https://recyclarr.dev) (`recyclarr` container, config in [`recyclarr/`](recyclarr/)) syncs custom formats and scores into Sonarr and Radarr once a day. Releases with the title's **original** audio win, and releases that also carry English or Czech audio get a small bonus:

| Custom format | Score | Source |
|---|---|---|
| Language: Not Original | -1000 | TRaSH Guides |
| Dubs Only | -1000 | TRaSH Guides |
| Anime Dual Audio | +100 | TRaSH Guides |
| MULTi | +50 | TRaSH Guides |
| Audio: English | +50 | local, `recyclarr/custom-formats/` |
| Audio: Czech | +50 | local, `recyclarr/custom-formats/` |

Series use the Sonarr profile **Best quality** (also created by Recyclarr): highest quality first (4K, then 1080p; no Remux), falling back to 720p/480p/SD when nothing better exists. It upgrades until Bluray-2160p, because Sonarr won't move to a higher quality once the cutoff is met, so a low cutoff blocks e.g. a WEB-720p dub → 1080p dual audio upgrade.

This is a strong preference, not a hard block. Every quality profile has a minimum score of -5000, so a dub-only release is still grabbed when it's the only option. Upgrades are allowed up to a score of 300, so it's replaced once an original-audio release appears.

Setup:

1. Put the API keys of Sonarr and Radarr (Settings → General → API Key) into `.env` as `SONARR_API_KEY` / `RADARR_API_KEY`.
2. Create the config dir: `mkdir -p $ROOT_DIR/config/recyclarr-config` (owned by `$UID:mediacenter`, mode 775, like the other config dirs).
3. `docker compose up -d recyclarr`, then sync right away: `docker compose exec recyclarr recyclarr sync` (add `--preview` for a dry run).

Notes:

- Files that are already downloaded don't change by themselves. Run **Search Monitored** on a series or movie (or Wanted → Cutoff Unmet) to replace dub-only files.
- Jellyfin has no "original language" setting. Leave the preferred audio language empty so it plays the file's default track, and switch tracks during playback when needed.
- The image is pinned to Recyclarr v8: v9 is a breaking rewrite (server + API key), so it needs config changes before upgrading.
