from anchor_mat.__main__ import main


def test_mat_is_a_stub_until_as_01(capsys):
    assert main([]) == 1
    assert "not implemented yet: AS-01" in capsys.readouterr().err
