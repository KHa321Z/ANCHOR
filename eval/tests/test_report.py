import json
import shutil
from pathlib import Path

import pytest
from anchor_eval.logs import InputError, read_session
from anchor_eval.report import main

FIXTURES = Path(__file__).parent / "fixtures"
CLEAN = [FIXTURES / "synthetic-clean" / name for name in ("log.jsonl", "events.jsonl")]
MISTAKES = [
    FIXTURES / "synthetic-mistakes" / name for name in ("log.jsonl", "events.jsonl")
]
HASH = "0" * 63 + "e"


def run(out: Path, *sessions: list[Path]) -> int:
    arguments = ["--out", str(out)]
    for files in sessions:
        arguments += ["--session", *map(str, files)]
    return main(arguments)


def edited(tmp_path: Path, old: str, new: str, name: str = "log.jsonl") -> list[Path]:
    """A copy of the clean clip with one text replaced in one file."""
    folder = tmp_path / "synthetic-clean"
    shutil.copytree(CLEAN[0].parent, folder)
    text = (folder / name).read_text()
    assert old in text
    (folder / name).write_text(text.replace(old, new, 1))
    return [folder / "log.jsonl", folder / "events.jsonl"]


def test_both_files_carry_the_configuration_hash_and_the_figures(tmp_path):
    assert run(tmp_path, CLEAN, MISTAKES) == 0
    report = json.loads((tmp_path / "metrics.json").read_text())
    text = (tmp_path / "metrics.md").read_text()
    assert report["config_hash"] == HASH
    assert f"Configuration hash: `{HASH}`" in text
    assert [m["id"] for m in report["metrics"]] == [
        *["NFR-01", "NFR-02", "NFR-03", "NFR-09", "NFR-10"]
    ]
    assert (
        "| NFR-02 Next step latency | 2.500 s | 5 timed steps | p95 at most 2 s "
        "| not met |" in text
    )
    assert "Limit: C4 labels no end of a wrong action" in text


def test_without_labels_only_the_call_rate_has_a_figure(tmp_path):
    assert run(tmp_path, CLEAN[:1]) == 0
    text = (tmp_path / "metrics.md").read_text()
    assert text.count("| no data | 0 ") == 4
    assert text.count("| met |") == 1


def test_logs_of_different_configurations_are_refused(tmp_path, capsys):
    other = edited(tmp_path, HASH, "0" * 63 + "f")
    assert run(tmp_path / "out", MISTAKES, other) == 1
    assert "different configurations" in capsys.readouterr().err
    assert not (tmp_path / "out").exists()


def test_the_same_session_twice_is_refused(tmp_path, capsys):
    assert run(tmp_path / "out", CLEAN, CLEAN) == 1
    assert "more than once" in capsys.readouterr().err


@pytest.mark.parametrize(
    ("old", "new", "problem"),
    [
        ('"type": "header"', '"type": "session_start"', "line 1 is not the header"),
        ('"0.1.0"', '"0.2.0"', "written for C6 0.2.0; this reader is for 0.1"),
        (HASH, "none", "no valid config_hash"),
        ('"t": 21.2', '"t": 9', ":6: t goes back from 10.6 to 9"),
        ('"step_done"', '"step_finished"', ":4: unknown event type 'step_finished'"),
        ('"label": "expected"', '"text": ""', ":4: step_done has no label"),
        ('"t": 21.2', '"t": NaN', ":6: t is not a number"),
        ('{"type": "session_end"', '"type": "session_end"', "not JSON"),
        (', "replay": {"clip_id": "synthetic-clean"}', "", "cannot take labels"),
        ('"clip_id": "synthetic-clean"', '"clip_id": "b"', "not the labels of clip b"),
    ],
)
def test_a_log_that_cannot_be_measured_is_refused(tmp_path, old, new, problem):
    with pytest.raises(InputError, match=problem):
        read_session(*edited(tmp_path, old, new))


def test_hazard_labels_must_pair_up(tmp_path):
    files = edited(tmp_path, "hazard_start", "marker", "events.jsonl")
    with pytest.raises(InputError, match="ends at 44 but never started"):
        read_session(*files)


def test_unknown_fields_are_ignored_and_labels_may_be_empty(tmp_path):
    log, events = edited(tmp_path, '"t": 21.2', '"new": 1, "t": 21.2')
    events.write_text("")
    assert read_session(log, events).labels == []
