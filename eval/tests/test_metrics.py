"""The metrics against values worked out by hand.

The two fixture sessions (tests/fixtures/, synthetic) give, by hand:

NFR-01, hazard moments and the W5 of `battery_live`:
    clean      30 to 44 s   W5 from 32.4 to 45      shown
    mistakes   30 to 34 s   W5 from 35 to 36        missed: it came after the moment
    mistakes   40 to 50 s   W5 from 40.5 to 50      shown
    recall = 2 / 3 = 0.667, under 0.95

NFR-02, visible to next step shown:
    clean      remove_screw_1   10 -> 10.6    0.6 s
    clean      remove_screw_2   20 -> 21.5    1.5 s   (done at 21.2, shown at 21.5)
    clean      pry_cover        30 -> 32.5    2.5 s
    clean      unplug_battery   40            left out: the VLM confirmed it
    clean      remove_ssd       60 -> 61      1.0 s   (by a tap)
    clean      insert_ssd       80            never done: no time
    mistakes   remove_screw_1   52 -> 52.5    0.5 s
    five times: 0.5 0.6 1.0 1.5 2.5; rank = ceil(0.95 x 5) = 5; p95 = 2.5 s, over 2 s

NFR-03, of the seven labelled steps above:
    six done, one of them by a tap: 5 / 7 = 0.714; counting the tap, 6 / 7 = 0.857

NFR-09:
    clean      2 calls in 120 s = 1 per minute
    mistakes   4 calls in  60 s = 4 per minute
    together   6 calls in 180 s = 2 per minute, under 3

NFR-10, wrong action to its W6:
    pry_cover, transposition          5 -> 5.8     0.8 s
    remove_screw_1, wrong_execution  15 -> 16.2    1.2 s   (15.5 is another mistake's)
    pry_cover, transposition         25            no new W6
    two times: 0.8 1.2; rank = ceil(0.95 x 2) = 2; p95 = 1.2 s, over 1 s
"""

from pathlib import Path

import pytest
from anchor_eval import metrics
from anchor_eval.logs import Session, read_session

FIXTURES = Path(__file__).parent / "fixtures"
CONTRACT_LOG = (
    Path(__file__).parents[2] / "contracts/fixtures/log/valid/fixture-session.jsonl"
)


@pytest.fixture
def both() -> list[Session]:
    folders = [FIXTURES / "synthetic-clean", FIXTURES / "synthetic-mistakes"]
    return [read_session(f / "log.jsonl", f / "events.jsonl") for f in folders]


def session(events: list[dict], labels: list[dict] | None = None) -> Session:
    return Session({"session_id": "s"}, events, "", labels)


def visible(t: float, step: str = "a") -> dict:
    return {"type": "step_visible", "t": t, "step": step}


def shown(t: float, step: str) -> dict:
    return {"type": "step_shown", "t": t, "step": step, "group": 1}


def done(t: float, step: str = "a", label: str = "expected", **state: dict) -> dict:
    return {"type": "step_done", "t": t, "step": step, "label": label, "state": state}


def answer(t: float, fact: str, reason: str = "verify", result="confirmed") -> dict:
    results = [{"fact": fact, "result": result}]
    vlm = {"reason": reason, "outcome": "answered", "facts": [fact], "results": results}
    return {"type": "vlm_call", "t": t, "vlm": vlm}


def seen(fact: str, source: str = "crop") -> dict:
    return {fact: {"sources": [source]}}


def w6(t: float, step: str, mistake: str, label: str) -> dict:
    said = {"step": step, "mistake": mistake, "label": label}
    return {"type": "warning", "t": t, **said}


def wrong(t: float, step: str, mistake: str) -> dict:
    return {"type": "wrong_action_start", "t": t, "step": step, "mistake": mistake}


def call(t: float, *facts: str) -> dict:
    return {"type": "vlm_call", "t": t, "vlm": {"facts": list(facts)}}


# --- The fixtures, by hand ----------------------------------------------------------


def test_hazard_recall(both):
    m = metrics.hazard_recall(both)
    assert (m.value, m.cases, m.verdict) == (pytest.approx(2 / 3), 3, "not met")
    assert m.not_counted == ["synthetic-mistakes: battery_live at 30 s: no W5"]


def test_next_step_latency(both):
    m = metrics.next_step_latency(both)
    assert (m.value, m.cases, m.verdict) == (2.5, 5, "not met")
    assert m.counts == {
        "left out: needed a VLM call": 1,
        "timed, confirmed only by a tap": 1,
        "could not be timed": 1,
    }
    assert m.not_counted == ["synthetic-clean: insert_ssd at 80 s: never reported done"]


def test_step_recognition_with_each_reading_of_a_tap(both):
    m = metrics.step_recognition(both)
    assert (m.value, m.cases, m.verdict) == (pytest.approx(5 / 7), 7, "not met")
    assert m.counts["share if taps count as recognised"] == pytest.approx(6 / 7)
    assert m.counts["`step_done` events that answer no label"] == 0
    assert len(m.not_counted) == 2
    m = metrics.step_recognition(both, taps="recognised")
    assert (m.value, len(m.not_counted)) == (pytest.approx(6 / 7), 1)


def test_vlm_call_rate(both):
    m = metrics.vlm_call_rate(both)
    assert (m.value, m.cases, m.verdict) == (2, 2, "met")
    assert m.counts == {"calls": 6, "minutes": 3, "highest rate of one session": 4}


def test_warning_latency(both):
    m = metrics.warning_latency(both)
    assert (m.value, m.cases, m.verdict) == (1.2, 2, "not met")
    assert m.not_counted == [
        "synthetic-mistakes: transposition of pry_cover at 25 s: no new W6"
    ]


def test_the_contract_fixture():
    """C6's own example: two calls in 1520 s is 2 x 60 / 1520 = 0.0789 a minute. It has
    no labels, so nothing else has a figure."""
    log = [read_session(CONTRACT_LOG)]
    found = {m.id: m for m in (metric(log) for metric in metrics.ALL)}
    rate = found.pop("NFR-09")
    assert (rate.value, rate.verdict) == (pytest.approx(0.0789, abs=1e-4), "met")
    assert {(m.value, m.cases, m.verdict) for m in found.values()} == {
        (None, 0, "no data")
    }


# --- Cases the fixtures do not hold -------------------------------------------------


@pytest.mark.parametrize(
    ("count", "expected"), [(1, 1), (2, 2), (19, 19), (20, 19), (21, 20), (100, 95)]
)
def test_the_percentile_is_the_nearest_rank(count, expected):
    assert metrics.percentile_95(list(range(count, 0, -1))) == expected


@pytest.mark.parametrize(
    ("w5", "expected"),
    [
        ([("hazard", 5)], 1),  # on since before the moment, and never cleared
        ([("hazard", 5), ("hazard_cleared", 10)], 0),  # over as the moment starts
        ([("hazard", 20)], 0),  # shown as the moment ends
        ([("hazard", 19.9)], 1),
        ([], 0),
    ],
)
def test_a_w5_counts_only_during_the_moment(w5, expected):
    labels = [
        {"type": "hazard_start", "t": 10, "rule": "r"},
        {"type": "hazard_end", "t": 20, "rule": "r"},
    ]
    events = [{"type": kind, "t": t, "rule": "r"} for kind, t in w5]
    events.append({"type": "session_end", "t": 30, "outcome": "stopped"})
    assert metrics.hazard_recall([session(events, labels)]).value == expected
    for event in events[:-1]:
        event["rule"] = "another"
    assert metrics.hazard_recall([session(events, labels)]).value == 0


def test_a_step_reported_before_it_is_visible_is_not_recognised():
    one = session([shown(0, "a"), done(4), shown(4, "b")], [visible(5)])
    m = metrics.step_recognition([one])
    assert (m.value, m.counts["`step_done` events that answer no label"]) == (0, 1)
    assert m.not_counted == ["s: a at 5 s: reported done at 4 s, before it was visible"]
    assert metrics.next_step_latency([one]).verdict == "no data"


def test_a_step_done_twice_answers_each_label_once():
    labels = [visible(1), visible(10), visible(20)]
    m = metrics.step_recognition([session([done(2), done(21)], labels)])
    assert (m.value, m.not_counted) == (
        pytest.approx(2 / 3),
        ["s: a at 10 s: never reported done"],
    )


def test_a_label_that_marks_no_step_done_recognises_nothing():
    m = metrics.step_recognition([session([done(2, label="verify")], [visible(1)])])
    assert m.value == 0


@pytest.mark.parametrize(
    ("events", "left_out"),
    [
        # Asked about the step's own fact, then settled by a tap.
        ([done(4, screw={"sources": ["tap"]}), shown(4, "b"), call(3, "screw")], True),
        ([done(4, screw={}), shown(4, "b"), call(3, "ssd")], False),  # another fact
        ([done(4, screw={}), shown(4, "b"), call(3)], False),  # a heartbeat
        ([done(4, screw={}), shown(4, "b"), call(1, "screw")], False),  # before it
    ],
)
def test_a_step_that_needed_a_vlm_call_is_left_out(events, left_out):
    events = sorted([shown(0, "a"), *events], key=lambda e: e["t"])
    m = metrics.next_step_latency([session(events, [visible(2)])])
    assert m.cases == (0 if left_out else 1)
    assert m.counts.get("left out: needed a VLM call", 0) == left_out


def test_steps_with_no_next_step_due_are_left_out():
    """Screw c is done while screw a is on screen, so nothing new is due; b is last."""
    events = [
        *[shown(0, "a"), done(5, "c"), done(7, "a"), shown(7, "b"), done(9, "b")],
        {"type": "session_end", "t": 9, "outcome": "completed"},
    ]
    labels = [visible(4, "c"), visible(6, "a"), visible(8, "b")]
    m = metrics.next_step_latency([session(events, labels)])
    assert (m.value, m.cases, m.verdict) == (1, 1, "met")
    assert m.counts["left out: another step was on screen, and stayed"] == 1
    assert m.counts["left out: the last step"] == 1


def test_two_steps_done_together_both_wait_for_the_next():
    events = [shown(0, "a"), done(5, "a"), done(5, "b"), shown(5, "c")]
    m = metrics.next_step_latency([session(events, [visible(3, "a"), visible(4, "b")])])
    assert (m.value, m.cases) == (2, 2)


def test_a_missing_time_can_leave_the_verdict_undecided():
    """One untimed case in 2 may be the slow one; one in 20 is within the 5%."""
    one = session([shown(0, "a"), done(2), shown(2, "b")], [visible(1), visible(3)])
    m = metrics.next_step_latency([one])
    assert (m.value, m.cases, m.verdict) == (1, 1, "undecided")
    good = [session([shown(0, "a"), done(2), shown(2, "b")], [visible(1)])] * 18
    assert metrics.next_step_latency([*good, one]).verdict == "met"


def test_the_targets_include_their_limit():
    """14.3 - 12.3 is a little over 2 in floating point; the time is exactly 2 s."""
    one = session([shown(0, "a"), done(14.3), shown(14.3, "b")], [visible(12.3)])
    assert metrics.next_step_latency([one]).verdict == "met"
    calls = [*[call(t) for t in (1, 2, 3)], {"type": "session_end", "t": 60}]
    assert metrics.vlm_call_rate([session(calls)]).verdict == "met"


def test_a_warning_that_does_not_say_what_it_is_for_matches_nothing():
    start = {"type": "wrong_action_start", "t": 1, "step": "a", "mistake": "deletion"}
    warning = {"type": "warning", "t": 1.5, "label": "off_graph"}
    m = metrics.warning_latency([session([warning], [start])])
    assert (m.value, m.verdict, len(m.not_counted)) == (None, "no data", 1)


def test_a_log_cut_short_is_named():
    m = metrics.vlm_call_rate([session([call(30)]), session([])])
    assert (m.value, m.cases, len(m.not_counted)) == (2, 1, 2)


def test_a_warning_answers_only_the_action_it_is_for():
    """Same step, other mistake: no answer. The W6 at 11 s answers the second label,
    not the first."""

    def action(t: float) -> dict:
        return {
            "type": "wrong_action_start",
            "t": t,
            "step": "a",
            "mistake": "deletion",
        }

    def warning(t: float, mistake: str) -> dict:
        w6 = {"type": "warning", "t": t, "step": "a", "mistake": mistake}
        return {**w6, "label": "out_of_order"}

    events = [warning(1.2, "transposition"), warning(11, "deletion")]
    m = metrics.warning_latency([session(events, [action(1), action(10)])])
    assert (m.value, m.cases, m.verdict) == (1, 1, "undecided")
    assert m.not_counted == ["s: deletion of a at 1 s: no new W6"]
    assert m.counts["timed, warned only once the action was finished"] == 1


def test_a_step_shown_after_a_later_step_was_done_answers_that_one():
    """The step after a never appeared: what is shown at 9 s follows b."""
    events = [shown(0, "a"), done(2, "a"), done(9, "b"), shown(9, "c")]
    m = metrics.next_step_latency([session(events, [visible(1, "a")])])
    assert (m.verdict, m.not_counted) == (
        "no data",
        ["s: a at 1 s: done, but no next step shown"],
    )


# --- Review round 1 of #140. The log shapes in R1 to R4 are what `anchor-replay` wrote
# for these sequences, with times shortened. ------------------------------------------


def test_a_w5_ends_with_the_log():
    """R1. The replay stops with the battery live, and writes no `hazard_cleared`."""
    events = [
        {"type": "hazard", "t": 32.4, "rule": "r"},
        {"type": "session_end", "t": 33, "outcome": "stopped"},
    ]
    labels = [
        *[{"type": "hazard_start", "t": 30, "rule": "r"}],
        *[{"type": "hazard_end", "t": 33, "rule": "r"}],
        *[{"type": "hazard_start", "t": 60, "rule": "r"}],
    ]
    for log in (events, events[:1]):  # with its `session_end`, and cut before it
        m = metrics.hazard_recall([session(log, labels)])
        assert (m.value, m.cases, m.verdict) == (0.5, 2, "not met")
        end = log[-1]["t"]
        assert m.not_counted == [f"s: r at 60 s: the log ends at {end:g} s"]


@pytest.mark.parametrize("result", ["confirmed", "rejected"])
def test_a_step_released_by_an_answer_about_another_is_left_out(result):
    """R2. The screw's change waited for the answer about the battery, then both were
    done (or, once rejected, the screw alone, out of order)."""
    battery = done(35, "unplug", **seen("battery", "vlm"))
    events = [
        *[shown(28, "unplug"), answer(35, "battery", result=result)],
        *([battery] if result == "confirmed" else []),
        *[done(35, "screw", **seen("ssd_screw")), shown(35, "ssd")],
    ]
    m = metrics.next_step_latency([session(events, [visible(30, "screw")])])
    assert (m.value, m.counts["left out: needed a VLM call"]) == (None, 1)


@pytest.mark.parametrize(
    ("events", "open_meanwhile"),
    [
        # Answered before the step was done: the log does not show that it waited.
        ([answer(33, "battery"), done(35, "screw", **seen("ssd_screw"))], True),
        # Done before the answer at the same moment: the answer did not release it.
        ([done(35, "screw", **seen("ssd_screw")), answer(35, "battery")], True),
        # No answer, or one that settles nothing, releases nothing.
        (
            [
                answer(35, "battery", result="inconclusive"),
                done(35, "screw", **seen("ssd_screw")),
            ],
            True,
        ),
        # A question of a kind that holds no change back, and one before the label.
        (
            [
                answer(35, "battery", reason="off_graph"),
                done(35, "screw", **seen("ssd_screw")),
            ],
            False,
        ),
        ([answer(29, "battery"), done(35, "screw", **seen("ssd_screw"))], False),
    ],
)
def test_a_step_not_shown_to_have_waited_is_timed(events, open_meanwhile):
    events = [shown(28, "screw"), *events, shown(35, "ssd")]
    m = metrics.next_step_latency([session(events, [visible(30, "screw")])])
    assert (m.value, m.verdict) == (5, "not met")
    what = "timed, though a question about another fact was open meanwhile"
    assert m.counts.get(what, 0) == open_meanwhile


def test_a_step_that_changes_another_steps_screen_is_timed():
    """R3. The SSD's screw comes out again while the cover's refit is on screen."""
    events = [
        *[shown(10, "refit_cover"), done(25, "remove_ssd_screw", "out_of_order")],
        *[shown(25, "refit_ssd_screw"), done(31, "refit_ssd_screw")],
        shown(31, "refit_cover"),
    ]
    labels = [visible(20, "remove_ssd_screw"), visible(30, "refit_ssd_screw")]
    m = metrics.next_step_latency([session(events, labels)])
    assert (m.value, m.cases, m.verdict) == (5, 2, "not met")
    assert m.counts["timed, done while another step was on screen"] == 1


def test_a_step_shown_for_another_reason_answers_no_step():
    """R7 (round 2). Screw 2 is done while screw 1 is on screen, and stays there. At 12 s
    the user touches screw 3, which shows its step: not because of screw 2."""
    events = [
        *[shown(3, "screw_1"), done(5.5, "screw_2"), shown(12, "screw_3")],
        *[done(14, "screw_3"), shown(14, "screw_1")],
    ]
    labels = [visible(5, "screw_2"), visible(13.5, "screw_3")]
    m = metrics.next_step_latency([session(events, labels)])
    assert (m.value, m.cases, m.verdict) == (0.5, 1, "met")
    assert m.counts["left out: another step was on screen, and stayed"] == 1


REASSEMBLY = [
    done(4, "remove_screw_1", **seen("screw_1")),
    done(5, "remove_screw_2", **seen("screw_2")),
]


def test_a_wrong_tool_is_logged_under_the_first_step_at_that_part():
    """R4. The wrong tool at screw 1's slot during its refit: the log says removal."""
    warning = w6(28.6, "remove_screw_1", "wrong_execution", "wrong_execution")
    refit = done(31, "refit_screw_1", **seen("screw_1"))
    label = wrong(28, "refit_screw_1", "wrong_execution")
    m = metrics.warning_latency([session([*REASSEMBLY, warning, refit], [label])])
    assert (m.value, m.cases, m.verdict) == (0.6, 1, "met")
    assert m.counts["timed, with a W6 that names another step at the same part"] == 1

    # A W6 at another screw is not for this action.
    other = {**warning, "step": "remove_screw_2"}
    m = metrics.warning_latency([session([*REASSEMBLY, other, refit], [label])])
    unmatched = [
        (
            "s: wrong_execution of refit_screw_1 at 28 s: no new W6 for it, but one for "
            "remove_screw_2 at 28.6 s"
        )
    ]
    assert (m.value, m.not_counted) == (None, unmatched)

    # The refit is never done, so the log cannot say that both are at one part.
    m = metrics.warning_latency([session([*REASSEMBLY, warning], [label])])
    assert (m.value, m.not_counted) == (
        None,
        [unmatched[0].replace("remove_screw_2", "remove_screw_1")],
    )


def test_an_attempt_is_logged_under_the_step_attempted():
    """R4 since INC-46: an attempt at the refit names the refit. A W6 for a finished
    change names what was done, so it never answers for another step."""
    refit = done(31, "refit_screw_1", **seen("screw_1"))
    label = wrong(28, "refit_screw_1", "transposition")
    attempt = w6(28.6, "refit_screw_1", "transposition", "out_of_order_attempt")
    m = metrics.warning_latency([session([*REASSEMBLY, attempt, refit], [label])])
    assert (m.value, m.cases) == (0.6, 1)
    finished = w6(28.6, "remove_screw_1", "transposition", "out_of_order")
    m = metrics.warning_latency([session([*REASSEMBLY, finished, refit], [label])])
    assert (m.value, len(m.not_counted)) == (None, 1)


def test_a_w6_already_on_screen_is_no_new_one():
    """R5."""
    warning = w6(3, "a", "deletion", "out_of_order_attempt")
    m = metrics.warning_latency([session([warning], [wrong(4, "a", "deletion")])])
    assert m.not_counted == ["s: deletion of a at 4 s: no new W6"]


def test_the_first_step_done_answers_a_label():
    """R6. Done at 2 s, undone, and done again at 30 s."""
    events = [shown(0, "a"), done(2), shown(2, "b"), shown(9, "a"), done(30)]
    m = metrics.next_step_latency([session([*events, shown(30, "b")], [visible(1)])])
    assert (m.value, m.cases) == (1, 1)
