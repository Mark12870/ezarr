# Bazarr: overlapping subtitles

Fan subtitles converted from ASS to SRT often have several lines on screen at the same time
(dialogue + a note or sign). SRT has no positions, so players such as the Jellyfin TV app draw
them in the same place, on top of each other. Bazarr has no built-in fix for this.

[`srt_fix_overlap.py`](srt_fix_overlap.py) merges subtitles that are on screen at the same time
into one block with the lines stacked. Files without overlaps are left untouched.

Bazarr runs it after every subtitle download. This folder is mounted into the container at
`/scripts` (`docker-compose.yml`), and in Bazarr under Settings → Subtitles → Post-Processing:

- Custom Post-Processing: on
- Command: `python3 /scripts/srt_fix_overlap.py "{{subtitles}}"`

Fix existing subtitles by hand (runs as the container user, so files keep their owner):

```bash
docker exec bazarr sh -c 'find /data/media -name "*.srt" -exec python3 /scripts/srt_fix_overlap.py {} +' | grep -v "^ok"
```
