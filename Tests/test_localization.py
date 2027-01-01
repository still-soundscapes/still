"""Validate 10-locale localization completeness, disambiguation, AppShortcuts, and WCAG contrast."""
import json
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
LOCALES = ('en', 'de', 'es', 'fr', 'it', 'ja', 'ko', 'pt-BR', 'zh-Hans', 'zh-Hant')


def _srgb_to_lin(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _luminance(rgb):
    r, g, b = rgb
    return 0.2126 * _srgb_to_lin(r) + 0.7152 * _srgb_to_lin(g) + 0.0722 * _srgb_to_lin(b)


def _contrast(c1, c2) -> float:
    l1, l2 = _luminance(c1), _luminance(c2)
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)


def _blend_over(fg, alpha, bg):
    return tuple(alpha * f + (1.0 - alpha) * b for f, b in zip(fg, bg))


def _parse_color_expr(expr: str):
    expr = expr.strip()
    if expr == 'Color.white':
        return (1.0, 1.0, 1.0), 1.0
    m = re.match(r'Color\(red:\s*([0-9.]+),\s*green:\s*([0-9.]+),\s*blue:\s*([0-9.]+)\)', expr)
    if m:
        return tuple(float(m.group(i)) for i in (1, 2, 3)), 1.0
    m = re.match(r'Color\.white\.opacity\(([0-9.]+)\)', expr)
    if m:
        return (1.0, 1.0, 1.0), float(m.group(1))
    raise AssertionError(f'Unrecognized color expression: {expr}')


class LocalizationAndContrastTests(unittest.TestCase):
    def test_localizable_xcstrings_complete_and_clean(self):
        data = json.loads((ROOT / 'Localizable.xcstrings').read_text(encoding='utf-8'))
        strings = data['strings']
        self.assertNotIn('Still', strings, 'Bare "Still" key collides with widget name and Veil slider')
        self.assertNotIn('Drift', strings, 'Bare "Drift" key collides with scene name and Veil slider')
        for stale in ('Ember', 'Warm hearth glow', 'Flicker', 'Minutes', 'Play %@ in Still', 'Set Still sleep timer to %@'):
            self.assertNotIn(stale, strings, f'Stale key {stale!r} should be removed')
        for key, entry in strings.items():
            locs = entry.get('localizations', {})
            for loc in LOCALES:
                val = locs.get(loc, {}).get('stringUnit', {}).get('value', '')
                self.assertTrue(val.strip(), f'Missing {loc} translation for {key!r}')
        intents_raw = (ROOT / 'Sources/Still/StillIntents.swift').read_text(encoding='utf-8')
        summaries = re.findall(r'Summary\("([^"]+)"\)', intents_raw)
        self.assertTrue(summaries, 'Expected at least one AppIntent Summary(...) declaration')
        for raw_summary in summaries:
            summary_key = re.sub(r'\\\(\\\.\$(\w+)\)', r'${\1}', raw_summary)
            placeholders = re.findall(r'\$\{\w+\}', summary_key)
            self.assertIn(summary_key, strings, f'Missing AppIntent summary key {summary_key!r} in Localizable.xcstrings')
            locs = strings[summary_key]['localizations']
            for loc in LOCALES:
                val = locs[loc]['stringUnit']['value']
                for ph in placeholders:
                    self.assertIn(ph, val, f'Missing placeholder {ph} in {summary_key!r} [{loc}]: {val!r}')
        widget_locs = strings['widget.displayName']['localizations']
        for loc in LOCALES:
            self.assertEqual(widget_locs[loc]['stringUnit']['value'], 'Still', f'widget.displayName altered in {loc}')
        self.assertNotEqual(
            strings['scene.drift.name']['localizations']['de']['stringUnit']['value'],
            strings['slider.veil.drift.label']['localizations']['de']['stringUnit']['value'],
        )
        self.assertNotEqual(
            strings['slider.drift.cabin.label']['localizations']['de']['stringUnit']['value'],
            strings['Cabin']['localizations']['de']['stringUnit']['value'],
        )
        # Explicit assertions preventing rotated ja/ko/pt-BR Drift translations.
        self.assertEqual(strings['scene.drift.name']['localizations']['ja']['stringUnit']['value'], 'ドライブ')
        self.assertEqual(strings['scene.drift.name']['localizations']['ko']['stringUnit']['value'], '드리프트')
        self.assertEqual(strings['scene.drift.name']['localizations']['pt-BR']['stringUnit']['value'], 'Deriva')
        self.assertEqual(strings['slider.drift.cabin.label']['localizations']['ja']['stringUnit']['value'], '車内')
        self.assertEqual(strings['slider.drift.cabin.label']['localizations']['ko']['stringUnit']['value'], '실내')
        self.assertEqual(strings['slider.drift.cabin.label']['localizations']['pt-BR']['stringUnit']['value'], 'Cabine')

        # General script sanity across all 10 locales.
        has_hangul = re.compile(r'[\uAC00-\uD7AF\u1100-\u11FF]')
        has_kana = re.compile(r'[\u3040-\u30FF]')
        has_cjk = re.compile(r'[\u4E00-\u9FFF]')
        for key, entry in strings.items():
            if key == 'widget.displayName':
                continue
            locs = entry.get('localizations', {})
            for loc in LOCALES:
                val = locs[loc]['stringUnit']['value']
                if val in ('Still', 'AirPlay', 'OK'):
                    continue
                if loc == 'ko':
                    self.assertTrue(has_hangul.search(val), f'Expected Hangul in {key!r} [ko]: {val!r}')
                elif loc == 'ja':
                    self.assertFalse(has_hangul.search(val), f'Unexpected Hangul in {key!r} [ja]: {val!r}')
                    self.assertTrue(has_kana.search(val) or has_cjk.search(val),
                                    f'Expected Kana/CJK in {key!r} [ja]: {val!r}')
                elif loc in ('zh-Hans', 'zh-Hant'):
                    self.assertFalse(has_hangul.search(val), f'Unexpected Hangul in {key!r} [{loc}]: {val!r}')
                    self.assertFalse(has_kana.search(val), f'Unexpected Kana in {key!r} [{loc}]: {val!r}')
                    self.assertTrue(has_cjk.search(val), f'Expected CJK in {key!r} [{loc}]: {val!r}')
                else:
                    self.assertFalse(has_hangul.search(val) or has_kana.search(val) or has_cjk.search(val),
                                     f'Unexpected CJK/Hangul/Kana in {key!r} [{loc}]: {val!r}')

    def test_app_shortcuts_xcstrings_complete_and_no_siri_trademark(self):
        sc_path = ROOT / 'AppShortcuts.xcstrings'
        self.assertTrue(sc_path.is_file(), 'AppShortcuts.xcstrings missing')
        raw = sc_path.read_text(encoding='utf-8')
        self.assertNotIn('siri', raw.lower(), 'AppShortcuts.xcstrings must not mention Siri (ITMS-90626)')
        intents_raw = (ROOT / 'Sources/Still/StillIntents.swift').read_text(encoding='utf-8')
        self.assertNotIn('siri', intents_raw.lower(), 'StillIntents.swift must not mention Siri (ITMS-90626)')
        data = json.loads(raw)
        for key, entry in data['strings'].items():
            locs = entry.get('localizations', {})
            for loc in LOCALES:
                values = locs.get(loc, {}).get('stringSet', {}).get('values', [])
                self.assertTrue(values and all('${applicationName}' in v for v in values),
                                f'Invalid AppShortcuts phrase for {key!r} [{loc}]: {values}')

    def test_palette_and_slider_track_wcag_contrast(self):
        src = (ROOT / 'Sources/Still/SceneArtwork.swift').read_text(encoding='utf-8')
        # Parse each SoundScene palette case in light and dark modes.
        case_blocks = re.findall(r'case \.(\w+):\s*base = ScenePalette\((.*?)\n\s*\)', src, re.S)
        self.assertEqual(len(case_blocks), 8, 'Expected all 8 SoundScene palettes')

        # Parse AppSurface card and sliderTrack colors directly from SceneArtwork.swift.
        dark_block = re.search(r'if scheme == \.dark \{(.*?)\n        \}', src, re.S)
        light_block = re.search(r'if scheme == \.dark \{.*?\n        \}\n(.*?)\n    \}\n\}', src, re.S)
        self.assertIsNotNone(dark_block, 'Missing dark AppSurface block')
        self.assertIsNotNone(light_block, 'Missing light AppSurface block')

        dark_card_m = re.search(r'card:\s*(Color\([^)]*\))', dark_block.group(1))
        light_card_m = re.search(r'card:\s*(Color\([^)]*\))', light_block.group(1))
        self.assertIsNotNone(dark_card_m, 'Missing dark card color')
        self.assertIsNotNone(light_card_m, 'Missing light card color')
        dark_card = _parse_color_expr(dark_card_m.group(1))[0]
        light_card = _parse_color_expr(light_card_m.group(1))[0]
        dark_btn_ink = (0.08, 0.09, 0.11)
        light_btn_ink = (1.0, 1.0, 1.0)

        for name, body in case_blocks:
            fields = {}
            for field in ('accent', 'heroTop', 'heroBottom', 'heroInk', 'heroSubtleInk'):
                m = re.search(rf'{field}:\s*dark\s*\?\s*(Color(?:\([^)]*\)|\.white))\s*:\s*(Color(?:\([^)]*\)|\.white))', body)
                self.assertIsNotNone(m, f'Missing {field} in {name}')
                fields[field] = (_parse_color_expr(m.group(1))[0], _parse_color_expr(m.group(2))[0])

            for mode_idx, (mode, card, btn_ink) in enumerate(((1, light_card, light_btn_ink), (0, dark_card, dark_btn_ink))):
                label = f'{name}/{"light" if mode_idx == 0 else "dark"}'
                accent = fields['accent'][mode]
                top = fields['heroTop'][mode]
                bot = fields['heroBottom'][mode]
                hi = fields['heroInk'][mode]
                sub = fields['heroSubtleInk'][mode]
                self.assertGreaterEqual(_contrast(btn_ink, accent), 4.5, f'{label} button contrast < 4.5')
                self.assertGreaterEqual(_contrast(accent, card), 4.5, f'{label} accent/card contrast < 4.5')
                self.assertGreaterEqual(min(_contrast(hi, top), _contrast(hi, bot)), 4.5, f'{label} heroInk < 4.5')
                self.assertGreaterEqual(min(_contrast(sub, top), _contrast(sub, bot)), 4.5, f'{label} heroSubtleInk < 4.5')

        # Check slider track non-text contrast >= 3.0 in both standard & increased contrast.
        dark_track_m = re.search(r'sliderTrack:\s*Color\.white\.opacity\(high\s*\?\s*([0-9.]+)\s*:\s*([0-9.]+)\)', dark_block.group(1))
        self.assertIsNotNone(dark_track_m, 'Missing dark sliderTrack color')
        dark_track_high = _blend_over((1.0, 1.0, 1.0), float(dark_track_m.group(1)), dark_card)
        dark_track_std = _blend_over((1.0, 1.0, 1.0), float(dark_track_m.group(2)), dark_card)

        light_track_m = re.search(
            r'sliderTrack:\s*high\s*\?\s*(Color(?:\([^)]*\)|\.white))\s*:\s*(Color(?:\([^)]*\)|\.white))',
            light_block.group(1),
        )
        self.assertIsNotNone(light_track_m, 'Missing light sliderTrack color')
        light_track_high = _parse_color_expr(light_track_m.group(1))[0]
        light_track_std = _parse_color_expr(light_track_m.group(2))[0]

        self.assertGreaterEqual(_contrast(dark_track_std, dark_card), 3.0)
        self.assertGreaterEqual(_contrast(dark_track_high, dark_card), 4.5)
        self.assertGreaterEqual(_contrast(light_track_std, light_card), 3.0)
        self.assertGreaterEqual(_contrast(light_track_high, light_card), 4.5)

    def test_app_intent_enums_match_domain_enums(self):
        cfg = (ROOT / 'Sources/Still/SceneConfiguration.swift').read_text(encoding='utf-8')
        intents = (ROOT / 'Sources/Still/StillIntents.swift').read_text(encoding='utf-8')

        def extract_cases(source, enum_name):
            m = re.search(rf'enum {enum_name}:.*?\n\}}', source, re.S)
            self.assertIsNotNone(m, f'Missing enum {enum_name}')
            names = []
            for line in m.group(0).splitlines():
                stripped = line.strip()
                if stripped.startswith('case ') and ':' not in stripped:
                    decl = stripped[len('case '):]
                    for part in decl.split(','):
                        name = part.split('=')[0].strip()
                        if name:
                            names.append(name)
            return names

        self.assertEqual(extract_cases(intents, 'SoundSceneAppEnum'), extract_cases(cfg, 'SoundScene'))
        self.assertEqual(extract_cases(intents, 'SleepTimerAppEnum'), extract_cases(cfg, 'SleepTimerDuration'))


if __name__ == '__main__':
    unittest.main()
