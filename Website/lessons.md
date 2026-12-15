# Lesson file format

**Versions 1 and 2 · Draft · 14 December 2026**

A portable lesson contains the notes and timing you need to play a tab without the source recording. Use it to make a player, an editor or a practice tool.

[First Light, 64 notes](/first-light.glesson) · [One open string](/minimal.glesson) · [JSON Schema](/lesson.schema.json) · [Python validator](/validate.py)

This file has no signature. A [Community edition](/developers/protocol/v1/) uses a separate signed envelope and different encoding rules. The Mac stores private lessons in a third format.

## Read and write a lesson

Save the validator, the schema and either example in the same folder. In a Python environment with the jsonschema package, run the commands below. The validator works offline.

~~~sh
python3 validate.py first-light.glesson
~~~

Use this Python example to read the study, print the first event and write an edited copy.

~~~python
from pathlib import Path
import json
from validate import read_lesson

doc = read_lesson(Path("first-light.glesson"))
print(doc["score"]["events"][0])
doc["title"] = "Practice copy"
out = Path("copy.glesson")
with out.open("x", encoding="utf-8") as f:
    json.dump(doc, f, ensure_ascii=False, allow_nan=False)
read_lesson(out)
~~~

## File rules

The standard extension is **.glesson**. Guitar Lessons 0.18 also accepts **.glessons** for a single lesson. Both extensions use the same format.

Use UTF-8 JSON with the extension **.glesson** and media type **application/json**. Limit the entire file to 4,194,304 bytes. Use one object and unique field names. Omit absent optional fields. Do not use null, non-finite numbers or extra fields. Readers must reject unsupported versions. A future incompatible change needs a new version and an explicit conversion. Keep the original when converting.

Include **version** (integer 1 or 2), **title** (1 to 240 characters with some visible text), **artist** (up to 160 characters, possibly empty), and **score**. The schema lists all length limits and disallowed control characters. The validator also checks relationships between fields.

## YouTube playback

Version 1 is an offline lesson. It cannot include a video ID. Version 2 requires one extra top-level field, **videoID**. Use exactly 11 ASCII letters, digits, underscores or hyphens. Never include a URL, query parameters, a file path or a recording. Use the original performance. The score and all timing fields have the same meaning in both versions.

Guitar Lessons 0.18 opens version 2 in the embedded YouTube player. Opening the lesson connects to YouTube. Playback starts when you press Play. If the video is unavailable, the tab still works. Other readers can play the score offline and ignore the video ID after validation.

To make a copy for Guitar Lessons 0.17, remove **videoID** and set **version** to 1. Keep the original file. Do not infer a video from the title, notes or artist.

## Score fields

| Field | Meaning |
| --- | --- |
| duration | Total seconds from 0.75 through 900. |
| tuning | Four to eight open strings in order from string 1 to the last. Standard tuning is E B G D A E, high to low. Use A through G with an optional sharp, flat and octave from 0 to 7. Without an octave, use the pitch nearest that string in standard tuning. |
| capo | Integer from 0 to 36. Zero means no capo. |
| events | From 1 to 16,000 attacks. Each can contain multiple notes. |
| sections | From 1 to 512 markers with time and name. |
| tips | From 1 to 2,048 practice cues with time, headline, body and chord. |
| sync | Up to 1,024 pairs of score seconds and playback seconds. Use an empty list for ordinary timing. Each axis must increase strictly between zero and duration. Interpolate linearly between pairs, including implicit endpoints at zero and duration. |
| delay | Add these seconds after interpolation. Keep its absolute value below duration. Clamp playback to the lesson range. |

Order events, sections and tips separately by time. Times may repeat. Each time must be at least zero and strictly below duration. Keep ringing notes within the playback range.

## Events and notes

Each event has **time** in seconds, **duration** in seconds from 0.000001 through 901, **bar** from 0 to 100000 (zero means unknown), and **notes**. Use each string at most once in an event. Optional **chord** names a shape. Optional **attack** describes the action, such as down, up, pick, pluck, legato, tap or mute. Optional **evidence** records the source of a suggestion, such as visible, inferred or edited.

Each note has **string** starting at 1, **fret** from 0 to 36 relative to the capo, and **tech**. Use an empty string for ordinary picking. Common effects include b for bend, / for slide, h/p for hammer-on or pull-off, ~ for vibrato, × for mute, PM for palm mute, ◇ for harmonic and tie for a sustained note. Preserve unfamiliar labels as text.

Optional **finger** uses 0 for open, 1 through 4 for index through little finger and 5 for thumb. Optional **pick** uses p, i, m and a for the right thumb, index, middle and ring finger.

## Rejection examples

Change the first note in the minimal example to string 7. A six-string tuning cannot play it. Try sync pairs `[[1, 1.5], [1.5, 1]]` to test backward timing. Adding a media path to any object also invalidates the file.

Treat labels as plain text. Never run code or open links from them. Export only the listed fields. Review titles, artist names and free text before sharing. The Mac app replaces section names and practice notes by default. Sharing a file does not establish rights to a song. The original examples, documentation and code use the [Apache License 2.0](https://github.com/eranshir/GuitarLessons/blob/main/LICENSE). This license does not cover other people’s music.
