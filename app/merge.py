"""Merge visually inseparable species into one 'complex' class.

Reads models/merge_groups.json (next to classifier.onnx), for example:
    { "Pterois volitans-miles complex": ["Pterois volitans", "Pterois miles"] }

Works in two situations:
  * old model that still outputs both species -> their probabilities are summed into the group label
  * retrained model that already outputs the group label -> nothing to merge, the file is still used
    to look up the member species (location checks, GBIF map points, verification).
"""
import json

from .config import settings

GROUPS: dict[str, list[str]] = {}
MEMBER_TO_GROUP: dict[str, str] = {}


def load() -> None:
    GROUPS.clear()
    MEMBER_TO_GROUP.clear()
    path = settings.classifier_path.parent / "merge_groups.json"
    if path.exists():
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        for group, members in data.items():
            GROUPS[group] = list(members)
            for member in members:
                MEMBER_TO_GROUP[member] = group


def canonical(label):
    """Group label for a member species; any other label is returned unchanged."""
    return MEMBER_TO_GROUP.get(label, label)


def members(label: str) -> list[str]:
    """Real species behind a label (a group's members, or just [label])."""
    return GROUPS.get(label, [label])


def aliases(label: str) -> list[str]:
    """Every label that should count as the same thing when filtering stored data."""
    return [label] + GROUPS[label] if label in GROUPS else [label]


load()