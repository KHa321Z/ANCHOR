from anchor_ml import export


def test_export_is_a_stub_until_ml_12(capsys):
    assert export.main(["--model", "screws"]) == 1
    assert "not implemented yet: ML-12" in capsys.readouterr().err
