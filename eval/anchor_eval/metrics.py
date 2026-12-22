"""NFR-01, 02, 03, 09 and 10 from session logs (report Table 4.2, Section 4.4).

One function per requirement. Each takes the sessions it pools and returns a `Metric`
with the number of cases behind its figure. Where the report leaves a point open, the
reading used here is in INC-47 (`docs/report-deltas.md`).
"""

from __future__ import annotations

import math
from collections import Counter
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any, Literal

from anchor_eval.logs import Session

Verdict = Literal["met", "not met", "undecided", "no data"]
Event = dict[str, Any]

# Report Table 4.2: the provisional targets, by requirement. allow-literal: these are
# what the system is judged against, not settings it runs with.
TARGETS = {"NFR-01": 0.95, "NFR-02": 2.0, "NFR-03": 0.9, "NFR-09": 3.0, "NFR-10": 1.0}

# Report Table 5.7: the labels after which the sequencer marks the step done.
DONE_LABELS = frozenset({"expected", "recovery_step", "skipped", "out_of_order"})
# Report 5.6.4 and 5.8.4: the questions that hold a change back until they are answered.
HOLDING_REASONS = frozenset({"verify", "fine_state", "hazard_clear"})
# Report Algorithm 3: the warnings raised by a contact, whose step is chosen by the part
# touched. The others name the step that was done.
CONTACT_LABELS = frozenset({"wrong_execution", "out_of_order_attempt"})


@dataclass
class Metric:
    """One requirement's figure. `value` is None when there is no case to compute it."""

    id: str
    name: str
    definition: str
    target: str
    unit: Literal["share", "s", "calls/min"]
    value: float | None = None
    cases: int = 0
    cases_are: str = ""
    verdict: Verdict = "no data"
    counts: dict[str, int | float] = field(default_factory=dict)
    """Other numbers needed to read the figure, by what they count."""
    not_counted: list[str] = field(default_factory=list)
    """Each case that was missed or could not be timed, and why."""
    limits: list[str] = field(default_factory=list)
    """What this figure cannot show with today's C6 and C4."""


def percentile_95(values: Sequence[float]) -> float:
    """The nearest-rank 95th percentile: the smallest value that at least 95% of the
    values do not exceed. With fewer than 20 values it is the largest (INC-47)."""
    rank = -(-95 * len(values) // 100)
    return sorted(values)[rank - 1]


def seconds_between(start: float, end: float) -> float:
    """Rounded to a microsecond, so 14.3 - 12.3 is 2 and not a little more."""
    return round(end - start, 6)


# --- NFR-01 -----------------------------------------------------------------------


def hazard_recall(sessions: Sequence[Session]) -> Metric:
    """Share of staged hazard moments during which the W5 of their rule was shown.

    Any overlap counts, however late the W5 came. A moment the log does not reach counts
    as missed (INC-47)."""
    metric = Metric(
        id="NFR-01",
        name="Hazard recall",
        definition=(
            "staged hazard moments (C4 `hazard_start` to `hazard_end`) during which the "
            "W5 of the same rule was on screen, over all of them"
        ),
        target="at least 0.95",
        unit="share",
        cases_are="staged hazard moments",
        limits=[
            "A step's own hazard note (also a W5) is not in C6, so it never counts."
        ],
    )
    shown = 0
    for session in sessions:
        spans = _hazard_spans(session)
        for moment in session.hazard_moments():
            metric.cases += 1
            if any(
                start < moment.end and end > moment.start
                for start, end in spans.get(moment.rule, [])
            ):
                shown += 1
            else:
                ended = moment.start >= session.seconds
                why = f"the log ends at {session.seconds:g} s" if ended else "no W5"
                metric.not_counted.append(
                    f"{session.id}: {moment.rule} at {moment.start:g} s: {why}"
                )
    metric.counts["shown"] = shown
    if metric.cases:
        metric.value = shown / metric.cases
        metric.verdict = "met" if metric.value >= TARGETS[metric.id] else "not met"
    return metric


def _hazard_spans(session: Session) -> dict[str, list[tuple[float, float]]]:
    """When each rule's W5 was on screen: from `hazard` to
    `hazard_cleared`, or to the end of the log, which says nothing after that."""
    spans: dict[str, list[tuple[float, float]]] = {}
    since: dict[str, float] = {}
    for event in session.events:
        if event["type"] == "hazard":
            since.setdefault(event["rule"], event["t"])
        elif event["type"] == "hazard_cleared" and event["rule"] in since:
            start = since.pop(event["rule"])
            spans.setdefault(event["rule"], []).append((start, event["t"]))
    for rule, start in since.items():
        spans.setdefault(rule, []).append((start, session.seconds))
    return spans


# --- Labelled steps, for NFR-02 and NFR-03 ----------------------------------------


@dataclass(frozen=True)
class LabelledStep:
    """One `step_visible` label and the `step_done` that answers it, if any."""

    step: str
    visible: float
    done: int | None
    """Index of the `step_done` in the session's events."""
    problem: str = ""


def labelled_steps(session: Session) -> list[LabelledStep]:
    """Pairs each labelled step with the first `step_done` of that step at or after the
    label and before the next label of the same step. No other time limit (INC-47)."""
    labels = session.labelled("step_visible")
    result = []
    for number, label in enumerate(labels):
        step, visible = label["step"], label["t"]
        again = [e["t"] for e in labels[number + 1 :] if e["step"] == step]
        relabelled = any(e["step"] == step for e in labels[:number])
        times = {
            index: event["t"]
            for index, event in enumerate(session.events)
            if _is_done(event) and event["step"] == step
        }
        until = again[0] if again else math.inf
        done = next((i for i, t in times.items() if visible <= t < until), None)
        problem = ""
        if done is None:
            early = [t for t in times.values() if t < visible]
            problem = "never reported done"
            if early and not relabelled:
                problem = f"reported done at {early[-1]:g} s, before it was visible"
        result.append(LabelledStep(step, visible, done, problem))
    return result


def _is_done(event: Event) -> bool:
    return event["type"] == "step_done" and event["label"] in DONE_LABELS


def _sources(done: Event) -> set[str]:
    entries = done.get("state", {}).values()
    return {source for entry in entries for source in entry.get("sources", [])}


# --- NFR-02 -----------------------------------------------------------------------


def next_step_latency(sessions: Sequence[Session]) -> Metric:
    """95th percentile of the time from a completed step first being clearly visible to
    the next step's widgets, for the steps that needed no VLM call."""
    metric = Metric(
        id="NFR-02",
        name="Next step latency",
        definition=(
            "95th percentile (nearest rank) of the time from C4 `step_visible` to the "
            "first `step_shown` after that step's `step_done`, without the steps that "
            "needed a VLM call"
        ),
        target="p95 at most 2 s",
        unit="s",
        cases_are="timed steps",
        limits=[
            (
                "In a replay, `t` is the clip's clock: the phone's processing and drawing "
                "time is not in the figure."
            ),
            (
                "`step_shown` is when the step was put on screen, not when each of its "
                "widgets was drawn."
            ),
        ],
    )
    times: list[float] = []
    skipped: Counter[str] = Counter()
    for session in sessions:
        for case in labelled_steps(session):
            where = f"{session.id}: {case.step} at {case.visible:g} s"
            if case.done is None:
                metric.not_counted.append(f"{where}: {case.problem}")
                continue
            shown, reason = _next_shown(session, case.done)
            if _needed_vlm(session, case, shown):
                skipped["left out: needed a VLM call"] += 1
            elif shown is not None:
                times.append(seconds_between(case.visible, shown))
                if _question_open(session, case):
                    skipped[
                        "timed, though a question about another fact was open meanwhile"
                    ] += 1
                if not _was_on_screen(session, case.done):
                    skipped["timed, done while another step was on screen"] += 1
                if _sources(session.events[case.done]) == {"tap"}:
                    skipped["timed, confirmed only by a tap"] += 1
            elif reason:
                skipped[f"left out: {reason}"] += 1
            else:
                metric.not_counted.append(f"{where}: done, but no next step shown")
    metric.counts.update(skipped)
    _judge_latency(metric, times)
    return metric


def _next_shown(session: Session, done: int) -> tuple[float | None, str]:
    """When the step after `events[done]` was shown; or None, and why no new step was
    due, if none was.

    With another step on screen, only a step shown at the same `t` is this one's result:
    the replay updates the screen once per input, at the input's `t`. A later one has
    another cause, such as the user touching another part (INC-47)."""
    events, now = session.events, session.events[done]["t"]
    if not _was_on_screen(session, done):
        for event in events[done + 1 :]:
            if event["type"] == "step_shown" and event["t"] == now:
                return now, ""
        return None, "another step was on screen, and stayed"
    for event in events[done + 1 :]:
        if event["type"] == "step_shown":
            return event["t"], ""
        if _is_done(event) and event["t"] > now:
            break
        if event["type"] == "session_end" and event["outcome"] == "completed":
            return None, "the last step"
    return None, ""


def _was_on_screen(session: Session, done: int) -> bool:
    """Whether the step on screen was `events[done]`, or one done at the same moment.
    True also if the log had shown no step yet."""
    events, now = session.events, session.events[done]["t"]
    together = {e["step"] for e in events if _is_done(e) and e["t"] == now}
    on_screen = [e["step"] for e in events[:done] if e["type"] == "step_shown"]
    return not on_screen or on_screen[-1] in together


def _needed_vlm(session: Session, case: LabelledStep, shown: float | None) -> bool:
    """The VLM confirmed the step; or was asked about one of its facts between the step
    being visible and the next one being shown; or its answer about another fact
    released the step, which had waited for it (report 5.6.4)."""
    done = session.events[case.done]  # type: ignore[index]
    if "vlm" in _sources(done):
        return True
    facts = set(done.get("state", {}))
    until = done["t"] if shown is None else shown
    return any(
        case.visible <= event["t"] <= until and _asked(event) & facts
        for event in session.of_type("vlm_call")
    ) or any(
        event["t"] == done["t"] and _settles(event)
        for event in session.events[: case.done]
        if event["type"] == "vlm_call"
    )


def _question_open(session: Session, case: LabelledStep) -> bool:
    """A question that could hold a step back ended between this one being visible and
    being done. Whether this step waited for it, the log does not say."""
    done = session.events[case.done]["t"]  # type: ignore[index]
    return any(
        case.visible <= event["t"] <= done
        and event["vlm"].get("reason") in HOLDING_REASONS
        for event in session.of_type("vlm_call")
    )


def _asked(call: Event) -> set[str]:
    vlm = call["vlm"]
    return {*vlm.get("facts", []), *(r["fact"] for r in vlm.get("results", []))}


def _settles(call: Event) -> bool:
    """A held-back change is released by an answer, confirmed or rejected. The replay
    logs the call when it ends, just before what the answer released."""
    vlm = call["vlm"]
    return vlm.get("reason") in HOLDING_REASONS and any(
        r["result"] in ("confirmed", "rejected") for r in vlm.get("results", [])
    )


# --- NFR-03 -----------------------------------------------------------------------


def step_recognition(
    sessions: Sequence[Session],
    *,
    taps: Literal["not_recognised", "recognised"] = "not_recognised",
) -> Metric:
    """Share of the labelled steps that the system correctly reported done.

    `taps` says what a step confirmed only by the user's tap counts as (INC-47)."""
    metric = Metric(
        id="NFR-03",
        name="Step recognition",
        definition=(
            "labelled steps (C4 `step_visible`) with a `step_done` of the same step at "
            "or after the label, over all of them; a step confirmed only by the user's "
            f"tap counts as {taps.replace('_', ' ')}"
        ),
        target="at least 90%",
        unit="share",
        cases_are="labelled steps",
        limits=[
            (
                "Neither C6 nor C4 says whether hands or tools hid parts in a clip, which "
                "Table 4.2 asks for: choose the clips accordingly."
            )
        ],
    )
    done = tapped = reported = 0
    for session in sessions:
        if session.labels is None:
            continue
        reported += sum(_is_done(e) for e in session.events)
        for case in labelled_steps(session):
            metric.cases += 1
            where = f"{session.id}: {case.step} at {case.visible:g} s"
            if case.done is None:
                metric.not_counted.append(f"{where}: {case.problem}")
                continue
            done += 1
            if _sources(session.events[case.done]) == {"tap"}:
                tapped += 1
                if taps == "not_recognised":
                    metric.not_counted.append(f"{where}: confirmed only by a tap")
    recognised = done if taps == "recognised" else done - tapped
    metric.counts = {
        "recognised": recognised,
        "confirmed only by a tap": tapped,
        "`step_done` events that answer no label": reported - done,
    }
    if metric.cases:
        metric.value = recognised / metric.cases
        metric.counts["share if taps count as recognised"] = done / metric.cases
        metric.verdict = "met" if metric.value >= TARGETS[metric.id] else "not met"
    return metric


# --- NFR-09 -----------------------------------------------------------------------


def vlm_call_rate(sessions: Sequence[Session]) -> Metric:
    """In-session VLM calls per minute, over all sessions together. Graph building is
    counted separately (report 6.2.2) and is no `vlm_call` event."""
    metric = Metric(
        id="NFR-09",
        name="VLM calls",
        definition=(
            "`vlm_call` events, whatever their outcome, over the minutes from session "
            "start to the last event, all sessions together"
        ),
        target="at most 3 per minute",
        unit="calls/min",
        cases_are="sessions",
        limits=["A replay's calls are the ones its observation file scripts."],
    )
    timed = [s for s in sessions if s.seconds > 0]
    for session in sessions:
        if session.seconds == 0:
            metric.not_counted.append(f"{session.id}: the session has no length")
        elif not session.ended:
            metric.not_counted.append(
                f"{session.id}: counted, but the log has no `session_end`"
            )
    calls = [len(s.of_type("vlm_call")) for s in timed]
    seconds = sum(s.seconds for s in timed)
    metric.cases = len(timed)
    metric.counts = {"calls": sum(calls), "minutes": round(seconds / 60, 3)}
    if timed:
        metric.value = sum(calls) * 60 / seconds
        metric.counts["highest rate of one session"] = max(
            n * 60 / s.seconds for n, s in zip(calls, timed, strict=True)
        )
        metric.verdict = "met" if metric.value <= TARGETS[metric.id] else "not met"
    return metric


# --- NFR-10 -----------------------------------------------------------------------


def warning_latency(sessions: Sequence[Session]) -> Metric:
    """95th percentile of the time from the start of a staged wrong action to its W6."""
    metric = Metric(
        id="NFR-10",
        name="Warning latency",
        definition=(
            "95th percentile (nearest rank) of the time from C4 `wrong_action_start` to "
            "the first new `warning` (W6) of the same mistake kind for that step, before "
            "the next label of that action"
        ),
        target="p95 at most 1 s",
        unit="s",
        cases_are="timed wrong actions",
        limits=[
            (
                "C4 labels no end of a wrong action, so those shorter than `min_time`, "
                "which Table 4.2 leaves out, cannot be left out here."
            ),
            (
                "In a replay, `t` is the clip's clock: the phone's processing and drawing "
                "time is not in the figure."
            ),
        ],
    )
    times: list[float] = []
    late = elsewhere = 0
    for session in sessions:
        starts = session.labelled("wrong_action_start")
        for number, start in enumerate(starts):
            until = next(
                (
                    s["t"]
                    for s in starts[number + 1 :]
                    if (s["step"], s["mistake"]) == (start["step"], start["mistake"])
                ),
                math.inf,
            )
            new = [
                w
                for w in session.of_type("warning")
                if start["t"] <= w["t"] < until and w.get("mistake") == start["mistake"]
            ]
            warning = next((w for w in new if _is_for(session, w, start)), None)
            if warning is None:
                other = next((w for w in new if "step" in w), None)
                metric.not_counted.append(
                    f"{session.id}: {start['mistake']} of {start['step']} at "
                    f"{start['t']:g} s: no new W6"
                    + (
                        f" for it, but one for {other['step']} at {other['t']:g} s"
                        if other
                        else ""
                    )
                )
                continue
            times.append(seconds_between(start["t"], warning["t"]))
            late += warning["label"] == "out_of_order"
            elsewhere += warning["step"] != start["step"]
    if late:
        metric.counts["timed, warned only once the action was finished"] = late
    if elsewhere:
        what = "timed, with a W6 that names another step at the same part"
        metric.counts[what] = elsewhere
    _judge_latency(metric, times)
    return metric


def _is_for(session: Session, warning: Event, action: Event) -> bool:
    """A W6 of the same mistake kind is for the action if it names the same step, or,
    when a contact raised it, another step at the same part: a wrong tool is logged
    under the first step there in plan order, which in reassembly is the removal
    (INC-46, INC-47). C6 makes a warning's step optional; a missing one matches nothing.
    """
    named, meant = warning.get("step"), action["step"]
    if named == meant:
        return True
    if named is None or warning["label"] not in CONTACT_LABELS:
        return False
    return bool(_changed_by(session, named) & _changed_by(session, meant))


def _changed_by(session: Session, step: str) -> set[str]:
    """The facts the step changed in this log: the only trace C6 has of its part."""
    return {
        fact
        for event in session.of_type("step_done")
        if event["step"] == step
        for fact in event.get("state", {})
    }


# --- Both latencies ---------------------------------------------------------------


def _judge_latency(metric: Metric, times: list[float]) -> None:
    """Sets the figure and the verdict. A case with no time (`not_counted`) may have
    been slow without limit, so "met" must hold even if every one was."""
    untimed = len(metric.not_counted)
    metric.cases = len(times)
    metric.counts["could not be timed"] = untimed
    if not times:
        return
    target_s = TARGETS[metric.id]
    metric.value = percentile_95(times)
    if metric.value > target_s:
        metric.verdict = "not met"
    elif percentile_95(times + [math.inf] * untimed) > target_s:
        metric.verdict = "undecided"
    else:
        metric.verdict = "met"


ALL = (
    hazard_recall,
    next_step_latency,
    step_recognition,
    vlm_call_rate,
    warning_latency,
)
