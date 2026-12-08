from anchor_pyref import replay


def test_replay_is_a_stub_until_ref_05(capsys):
    assert replay.main(["--clip", "clip", "--graph", "graph.json"]) == 1
    assert "not implemented yet: REF-05" in capsys.readouterr().err
