# A small plan in the shape of PLAN.md, for the sync_issues tests

## 3. How the work is organised

| Lane | What it builds | Paths it owns | Human owner | Hours |
| --- | --- | --- | --- | --- |
| AA | First lane | `aa/` | H-SYS | 9 |
| BB | Second lane | `bb/` | H-APP | 2 |

| Tag | Meaning |
| --- | --- |
| GPU | The active GPU PC |
| PHONE | The iPhone in hand |

## 7. Phases and gates

| Phase | Content | Hours | Tasks |
| --- | --- | --- | --- |
| 0 | Everything | 11 | 5 |

| Gate | Closes | Passes when | If it fails |
| --- | --- | --- | --- |
| GX | Phase 0 | `AA-03`: the gate task works, checked against `AA-01` | Fix it |

## 8. Tasks

### AA: First lane

Paths: `aa/`.

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `AA-01` | Start the lane | Pair | - | - | 2 | Started | - |
| `AA-02` | Second step, on the GPU | Agent | GPU | AA-01 | 3 | Done | Notes |
| `AA-03` | Gate task | Pair | GPU PHONE | AA-02 | 4 | Gate GX | What failed |

### BB: Second lane

| ID | Task | Who | Needs | After | h | Done when | Record |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `BB-01` | Right after the gate | Agent | - | AA-03 | 1 | Works | - |
| `BB-02` | Two steps after the gate | Human | - | BB-01, AA-01 | 1 | Works | - |

## 9. What can run in parallel

| Wave | Tasks that can run at the same time | Agent-led | Need hardware, data or keys |
| --- | --- | --- | --- |
| 1 | `AA-01` | 0 of 1 | - |
| 2 | `AA-02` | 1 of 1 | `AA-02` |
| 3 | `AA-03` | 0 of 1 | `AA-03` |
| 4 | `BB-01` | 1 of 1 | - |
| 5 | `BB-02` | 0 of 1 | - |

## 10. The longest chain

Not parsed.
