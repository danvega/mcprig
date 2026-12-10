# Judge 4: Visual Screen & Sheet Layout Audit Rubric (On-Demand / Major-Change Gate)

Run `./scripts/visual-audit.sh` after any major UI addition, new sheet/modal, toolbar change, or HIG polish pass.

## Step 1 — Deterministic Bounds Check (Zero AI)
- Every sheet and window must report `status == "PASS"` (`fittingWidth <= targetWidth + 4pt`) in `.factory/visual-audit/manifest.json`.
- Any `OVERFLOW` is an automatic **CRITICAL** failure (indicates clipped left/right edges inside macOS sheets).

## Step 2 — Visual Inspection of Rendered PNGs
Inspect the generated screenshots in `.factory/visual-audit/*.png` and score 1–5 on:
1. **Zero Clipping & Truncation**: No clipped titles, segmented pickers, buttons, or badges at default window/sheet sizes.
2. **Alignment & Balance**: Consistent padding (`16–24pt`), clean edge-to-edge card grids, no awkward trailing whitespace.
3. **macOS Native HIG Fidelity**: Pop-up menus used for 5+ choices (segmented controls capped at 2–4 short items), native materials, clear visual hierarchy, crisp primary action placement.
4. **Empty & Populated States**: Both empty states and dense populated states look intentional and legible.

## Ship Gate
- Zero `OVERFLOW` entries in `manifest.json`
- Zero Critical visual defects across all captured PNGs
- Visual Score >= **4.5 / 5.0**
