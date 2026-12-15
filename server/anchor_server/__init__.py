"""ANCHOR server (SRV lane): the FastAPI app of C5 on the GPU PC.

``anchor_server.app.create_app`` builds the app; ``python -m anchor_server`` runs
it. ``graph_builder/`` (GR) and ``vlm/`` (VLM) are separate lanes with their own
packages.
"""

__version__ = "0.1.0"
