import anchor_server


def test_package_is_importable():
    assert anchor_server.__version__ == "0.0.1"
