"""Run python3 validate.py example.glesson beside lesson.schema.json. Needs jsonschema 4."""
import json
import sys
from pathlib import Path
from jsonschema import Draft202012Validator, ValidationError

LIMIT = 4 * 1024 * 1024

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def read_lesson(path):
    require(path.is_file(), "Select a regular file")
    with path.open("rb") as stream:
        raw = stream.read(LIMIT + 1)
    require(len(raw) <= LIMIT, "File exceeds 4 MiB")
    doc = json.loads(raw.decode("utf-8"), parse_constant=lambda s: require(False, "Invalid number"))
    schema = json.loads(Path(__file__).with_name("lesson.schema.json").read_text(encoding="utf-8"))
    Draft202012Validator(schema).validate(doc)
    score = doc["score"]
    length = score["duration"]
    require(abs(score["delay"]) < length, "Delay exceeds lesson")
    for field in ("events", "sections", "tips"):
        last = 0
        for item in score[field]:
            require(last <= item["time"] < length, "Check timing in " + field)
            last = item["time"]
    for event in score["events"]:
        strings = [note["string"] for note in event["notes"]]
        require(max(strings) <= len(score["tuning"]), "String outside tuning")
        require(len(set(strings)) == len(strings), "Repeated string in event")
    last = (0, 0)
    for pair in score["sync"]:
        require(all(old < new < length for old, new in zip(last, pair)), "Invalid sync point")
        last = pair
    return doc

if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python3 validate.py FILE.glesson")
    try:
        doc = read_lesson(Path(sys.argv[1]))
        print(f"Valid lesson v{doc['version']},", len(doc["score"]["events"]), "events")
    except ValidationError as e:
        sys.exit("Invalid lesson field at " + e.json_path)
    except (ValueError, OSError, RecursionError) as e:
        sys.exit("Cannot read lesson. " + str(e))
