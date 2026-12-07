from dataclasses import dataclass


@dataclass(frozen=True)
class GateConfig:
    """Tunable values of the gate (report Table 6.3). All are provisional.

    tau_ssim, t_conf and min_time are the report's starting values; the rest
    are placeholders until they are set on bench recordings.
    """
    tau_ssim: float = 0.9      # frame skipped at or above this similarity
    t_conf: float = 0.5        # seconds a clear reading must last
    min_time: float = 0.5      # seconds a contact must last
    c_high: float = 0.6        # a value must score at least this ...
    c_low: float = 0.3         # ... and every other value below this
    occ_share: float = 0.5     # share of a part hidden that makes it unknown
    touch_share: float = 0.3   # share of a target a hand mask must cover
    h_touch: float = 0.015     # metres above the face that counts as touching
