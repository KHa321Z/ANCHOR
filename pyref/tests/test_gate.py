from anchor_pyref.config import GateConfig
from anchor_pyref.gate import Gate

CFG = GateConfig()
FPS = 10


def rd(present, absent, hidden=0.0):
    return {"scores": {"present": present, "absent": absent}, "hidden": hidden}


def run(gate, frames, state, start=0.0):
    outs = []
    for i, readings in enumerate(frames):
        outs.append(gate.step(start + i / FPS, readings, state))
    return outs


def changes(outs):
    return [c for o in outs for c in o.changes]


def test_lasting_change_sent_once():
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    outs = run(g, [{"s1": rd(0.05, 0.9)}] * 20, s)
    ch = changes(outs)
    assert len(ch) == 1 and ch[0][:2] == ("s1", "absent")
    first = next(i for i, o in enumerate(outs) if o.changes)
    assert first / FPS >= CFG.t_conf


def test_flicker_never_confirms():
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    frames = [{"s1": rd(0.1, 0.9)} if i % 3 else {"s1": rd(0.5, 0.5)} for i in range(40)]
    assert changes(run(g, frames, s)) == []


def test_occlusion_resets_run_then_change_after_uncover():
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    frames = [{"s1": rd(0.1, 0.9)}] * 3 + [{"s1": rd(0.1, 0.9, hidden=0.8)}] * 5 + [{"s1": rd(0.1, 0.9)}] * 10
    outs = run(g, frames, s)
    assert all(not o.changes for o in outs[:8])
    assert len(changes(outs)) == 1
    assert "s1" in outs[4].unknown


def test_skipped_frames_still_advance_time():
    # a change seen just before the scene goes still: the caller repeats the
    # last processed readings for skipped frames, each with its own time
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    last = {"s1": rd(0.1, 0.9)}
    outs = [g.step(0.0, last, s)] + [g.step(i / FPS, last, s) for i in range(1, 8)]
    assert len(changes(outs)) == 1


def test_assumed_value_is_confirmed_not_changed():
    g, s = Gate(CFG), {"s1": ("present", "assumed")}
    outs = run(g, [{"s1": rd(0.9, 0.05)}] * 10, s)
    assert changes(outs) == []
    assert [c[:2] for o in outs for c in o.confirmations] == [("s1", "present")]


def test_ambiguous_reported_once():
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    outs = run(g, [{"s1": rd(0.5, 0.45)}] * 30, s)
    assert sum(len(o.ambiguous) for o in outs) == 1


def test_untrusted_registration_reads_nothing():
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    outs = [g.step(i / FPS, {"s1": rd(0.1, 0.9)}, s, trusted=False) for i in range(10)]
    assert changes(outs) == [] and all("s1" in o.unknown for o in outs)


def test_waiting_fact_left_alone():
    g, s = Gate(CFG), {"s1": ("present", "observed")}
    outs = [g.step(i / FPS, {"s1": rd(0.1, 0.9)}, s, waiting={"s1"}) for i in range(10)]
    assert changes(outs) == [] and all("s1" in o.unknown for o in outs)


def contact(height, class_conf=0.9, obj="pry_metal"):
    return {"id": 1, "object": obj, "class_conf": class_conf, "target": "seam",
            "height": height, "tip_in_target": True, "conf": class_conf}


def test_hover_is_not_a_contact_touch_is_sent_once():
    g, s = Gate(CFG), {}
    hover = [g.step(i / FPS, {}, s, contacts=[contact(0.04)]) for i in range(10)]
    assert all(not o.contacts for o in hover)
    touch = [g.step(1 + i / FPS, {}, s, contacts=[contact(0.005)]) for i in range(10)]
    sent = [c for o in touch for c in o.contacts]
    assert len(sent) == 1 and sent[0]["object"] == "pry_metal"


def test_tool_with_unsure_class_is_unknown_tool():
    g, s = Gate(CFG), {}
    confs = [0.9, 0.9, 0.4, 0.9, 0.9, 0.9, 0.9, 0.9]
    outs = [g.step(i / FPS, {}, s, contacts=[contact(0.005, c)]) for i, c in enumerate(confs)]
    sent = [c for o in outs for c in o.contacts]
    assert sent[0]["object"] == "unknown_tool"


def test_short_wrong_action_gives_no_contact():
    g, s = Gate(CFG), {}
    outs = [g.step(i / FPS, {}, s, contacts=[contact(0.005)]) for i in range(3)]
    assert all(not o.contacts for o in outs)
