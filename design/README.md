# Dusk icon

[Umber](Dusk.icon) shows a graphite crescent over a silver disc. The menu bar uses the 18-point `UmberTemplate` and `UmberDimTemplate` images in [Resources](../Resources). The crescent becomes the brightest part when any display dims below minimum.

## Earlier icon study

Open [compare.png](compare.png) at 100% to judge the 18 px glyphs. Each row shows normal and below-minimum dimming at 18 px, then the same pair at 36 px. The black SVGs use alpha only. The white versions simulate template tinting.

## 1 · Afterglow
A setting sun, two reflections and the first evening star carry the same silhouette from the app tile to the menu bar.
Below minimum, the solid sun becomes a hollow arc. The horizon and star stay in place.

## 2 · Split eclipse
A diagonal seam divides a warm disc from a starry night half. Dimming opens the warm half up to the background.
The disc holds together at 32 px, though the small diagonal detail can suggest a disabled control at 18 px.

## 3 · Night window
A glowing arch frames a star. Below minimum the star drops to a low horizontal mark.
The state change is clear, though the arch can resemble a bell in the menu bar.

## 4 · Light bands
Three bands fade from amber to lilac beside an evening star. The middle band hollows out and the lowest band shortens when dimmed.
The levels suggest a control, though the small bars can also read as a list.

## Recommendation

**1 → 4 → 3 → 2.** Afterglow wins because the sunset still reads at 18 px on both bars and the change in fill is visible without looking for the star. Light bands comes second for its clear reduction in visible light. Night window has a strong state change but a less specific silhouette. Split eclipse relies most on fine detail.

Reviewed as static renders. Native menu bar tinting and alignment remain untested.
