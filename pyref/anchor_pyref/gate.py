"""The gate (report Section 5.5, Algorithm 2).

The gate turns per-frame readings into changes that are clear and lasting.
It reads the state but never writes it: only the sequencer does. Runs are
measured in seconds, not frames, so the gate behaves the same at any frame
rate. A frame skipped by the change check is passed in again with its own
time and the last processed readings, so a run still advances while the scene
is still.
"""
from dataclasses import dataclass, field

from .config import GateConfig

UNKNOWN = None


@dataclass
class GateOutput:
    changes: list = field(default_factory=list)        # Delta: (fact, value, confidence)
    confirmations: list = field(default_factory=list)  # Gamma: (fact, value, confidence)
    contacts: list = field(default_factory=list)       # E: dicts
    unknown: set = field(default_factory=set)          # Unk
    ambiguous: list = field(default_factory=list)      # facts reported once as ambiguous


@dataclass
class _Run:
    cand: object = UNKNOWN
    since: float = None
    scores: list = field(default_factory=list)
    sent: bool = False
    unclear_since: float = None
    ambiguous_sent: bool = False


@dataclass
class _Contact:
    start: float
    last_seen: float
    min_class_conf: float
    confs: list
    sent: bool = False


class Gate:
    def __init__(self, cfg: GateConfig = GateConfig(), agrees=None):
        """agrees(fact, obs, state_value) -> bool; defaults to equality.
        A fact kind may widen it, e.g. a head still in its hole agrees with
        'loosened' for a captive screw."""
        self.cfg = cfg
        self.agrees = agrees or (lambda k, obs, sv: obs == sv)
        self.runs = {}
        self.cons = {}

    # ---- facts -------------------------------------------------------
    def _clear_value(self, scores):
        c = self.cfg
        best = max(scores, key=scores.get) if scores else None
        if best is None or scores[best] < c.c_high:
            return UNKNOWN
        if any(s >= c.c_low for v, s in scores.items() if v != best):
            return UNKNOWN
        return best

    def _fact(self, t, k, reading, state, out):
        c, r = self.cfg, self.runs.setdefault(k, _Run())
        if reading["hidden"] >= c.occ_share:
            obs = UNKNOWN
            r.unclear_since = None
        else:
            obs = self._clear_value(reading["scores"])
            if obs is UNKNOWN:
                if r.unclear_since is None:
                    r.unclear_since = t
                if not r.ambiguous_sent and t - r.unclear_since >= c.t_conf:
                    out.ambiguous.append(k)
                    r.ambiguous_sent = True
            else:
                r.unclear_since, r.ambiguous_sent = None, False

        sv, status = state.get(k, (UNKNOWN, "assumed"))
        if obs is UNKNOWN:
            out.unknown.add(k)
            r.since = None
        elif self.agrees(k, obs, sv) and status == "observed":
            r.since = None
        elif r.since is None or obs != r.cand:
            r.cand, r.since, r.scores, r.sent = obs, t, [], False

        if r.since is not None:
            r.scores.append(reading["scores"][r.cand])
            if not r.sent and t - r.since >= c.t_conf:
                conf = sum(r.scores) / len(r.scores)
                target = out.confirmations if r.cand == sv else out.changes
                target.append((k, r.cand, conf))
                r.sent = True

    # ---- contacts ----------------------------------------------------
    def _contacts(self, t, contacts, trusted, out):
        c, seen = self.cfg, set()
        for x in contacts:
            if not trusted and not x.get("by_appearance", False):
                continue
            on_target = x.get("tip_in_target", False) or x.get("cover_share", 0.0) >= c.touch_share
            if x["height"] >= c.h_touch or not on_target:
                continue
            key = (x["id"], x["target"])
            seen.add(key)
            rec = self.cons.get(key)
            if rec is None:
                rec = self.cons[key] = _Contact(t, t, x.get("class_conf", 1.0), [])
            rec.last_seen = t
            rec.min_class_conf = min(rec.min_class_conf, x.get("class_conf", 1.0))
            rec.confs.append(x["conf"])
            if not rec.sent and t - rec.start >= c.min_time:
                if x["object"] == "hand":
                    obj = "hand"
                else:
                    obj = x["object"] if rec.min_class_conf >= c.c_high else "unknown_tool"
                out.contacts.append({"object": obj, "target": x["target"],
                                     "duration": t - rec.start,
                                     "confidence": sum(rec.confs) / len(rec.confs)})
                rec.sent = True
        # a contact ends only after it has been absent for t_conf seconds
        for key in [k for k, rec in self.cons.items()
                    if k not in seen and t - rec.last_seen >= c.t_conf]:
            del self.cons[key]

    # ---- one frame ---------------------------------------------------
    def step(self, t, readings, state, contacts=(), waiting=(), trusted=True):
        """
        t         frame time in seconds
        readings  {fact: {"scores": {value: score}, "hidden": share}}
        state     {fact: (value, "observed" | "assumed" | "inferred")}
        contacts  per-frame candidates: {"id", "object", "class_conf", "target",
                  "height", "tip_in_target" or "cover_share", "conf",
                  optional "by_appearance"}
        waiting   facts waiting for a VLM answer; left alone, reported unknown
        trusted   whether registration is trusted in this frame
        """
        out = GateOutput(unknown=set(waiting))
        if not trusted:
            out.unknown |= set(readings) | set(state)
            for r in self.runs.values():
                r.since = None
        else:
            for k, reading in readings.items():
                if k not in waiting:
                    self._fact(t, k, reading, state, out)
        self._contacts(t, contacts, trusted, out)
        return out
