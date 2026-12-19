# Accessibility checklist

At-a-glance a11y verification for reviews and pre-launch gates. Complements the
`shipping-and-launch` pre-launch checklist. The enforced bar (e.g. "zero critical or serious
axe violations") lives in `CONSTRAINTS.md` (see `constraint-driven-development`).

## Perceivable

- [ ] Text has sufficient contrast (WCAG 2.1 AA: 4.5:1 for normal text, 3:1 for large text)
- [ ] Images and icons have text alternatives; decorative images are hidden from assistive tech
- [ ] Video/audio have captions/transcripts where applicable
- [ ] Color is never the only carrier of meaning

## Operable

- [ ] All interactive elements are keyboard-reachable and operable (no keyboard traps)
- [ ] Focus order follows the visual/logical order; focus is visible
- [ ] Focus management is correct for modals, dynamic content, and route changes
- [ ] Touch targets are large enough; no drag-only interactions without an alternative

## Understandable

- [ ] Form fields have associated labels; error messages are descriptive and announced
- [ ] Validation errors identify the field and how to fix it
- [ ] Language of the page is set; plain language where possible

## Robust

- [ ] Valid HTML/semantics: landmarks, headings hierarchy, ARIA only where native semantics fall short
- [ ] Works with a screen reader (test the critical flow, not just the homepage)
- [ ] No accessibility warnings in axe-core or Lighthouse on the critical flow

## Verification

- [ ] Automated scan (axe-core / Lighthouse) shows zero critical or serious violations on the changed flows
- [ ] The critical user flow was completed keyboard-only, and with a screen reader
- [ ] Any new a11y budget in `CONSTRAINTS.md` names the command that enforces it and was test-fired
