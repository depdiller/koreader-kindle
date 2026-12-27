"""Local provider observations for KindleHF regression tests."""

import hashlib
import re

from ui.check_locale_library import require


URL = "http://localhost:1234/v1/chat/completions"
FILES = ("runner.json", "profile.json", "auth.tsv", "picker.png", "preset.png", "manual.png",
         "initial.lua", "saved.lua", "both.lua")


def settings(folder, failed):
    initial, saved, both = [(folder / (name + ".lua")).read_text().split("\n", 1)
                            for name in ("initial", "saved", "both")]
    require(initial[0] == saved[0] == both[0]
            and re.fullmatch(r"-- /.*/profile/settings/koassistant_settings\.lua", initial[0]),
            "Unexpected settings filename")
    anchor = '        ["gesture_actions"]'
    require(initial[1].startswith("return {\n") and initial[1].count(anchor) == 1
            and '["custom_providers"]' not in initial[1], "Unexpected initial providers")

    def provider(index, name, key):
        return f'''            [{index}] = {{
                ["api_key_required"] = {str(key).lower()},
                ["base_url"] = "{URL}",
                ["default_model"] = "",
                ["id"] = "custom_{name.lower().replace(" ", "_")}",
                ["name"] = "{name}",
            }},
'''
    expected = '        ["custom_providers"] = {\n' + provider(1, "LM Studio", failed)
    for (_, body), entry in ((saved, ""), (both, provider(2, "Manual", True))):
        require(body == initial[1].replace(anchor, expected + entry + "        },\n" + anchor),
                "Only local presets may opt out of API keys")
    return [hashlib.sha256(snapshot[1].encode()).hexdigest() for snapshot in (initial, saved, both)]


def observe(folder, size, failed):
    from PIL import Image

    lines = (folder / "auth.tsv").read_text().splitlines()
    cursor = iter(lines)

    def read(kind, name, count):
        parts = next(cursor, "").split("\t")
        require(parts[:2] == [kind, name] and len(parts) == count + 2, f"Expected {kind} {name}")
        return parts[2:]

    def box(name):
        x, y, w, h = map(int, read("box", name, 4))
        require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
                f"Invalid {name} geometry")
        return [x, y, x + w, y + h]

    scenes = {}
    for name, title, button, provider in (("picker", "Select local provider", "lm-studio", None),
                                         ("preset", "Add: LM Studio", "add", "LM Studio"),
                                         ("manual", "Add Custom Provider", "add", "Manual")):
        require(read("scene", name, 1) == [title], f"Wrong {name} screen")
        frame = box("frame")
        keyboard = box("keyboard") if provider else None
        if keyboard:
            require(keyboard[0] == 0 and tuple(keyboard[2:]) == size and frame[3] <= keyboard[1],
                    "Keyboard overlaps form")
        x, y, r, b = target = box(button)
        require(frame[0] <= x < r <= frame[2] and frame[1] <= y < b <= frame[3]
                and read("tap", button, 2) == [str((x+r)//2), str((y+b)//2)], "Incorrect tap target")
        if provider:
            read("notice", "Added provider: " + provider, 0)
        with Image.open(folder / (name + ".png")) as image:
            require(image.format == "PNG" and image.size == size, "Invalid screenshot")
            rgb = image.convert("RGB")
            dark, light = rgb.crop(target).convert("L").getextrema()
            require(dark < 195 and light > 220, "Invisible button")
            scenes[name] = [frame, keyboard, target, hashlib.sha256(rgb.tobytes()).hexdigest()]
    require(len({v[-1] for v in scenes.values()}) == 3, "Duplicate screenshot")

    def blocked(provider, count):
        return (f"response\tcustom_{provider}\ttrue\t{count}\tError: No API key found for provider "
                f"custom_{provider}. Set it in Settings → API Keys or apikeys.lua")

    actual = list(cursor)
    expected = (["keys\t★ LM Studio\t★ Manual", blocked("lm_studio", 0), blocked("manual", 0)] if failed else
                ["keys\t★ LM Studio (not required)\t★ Manual", "request\tcustom_lm_studio\t" + URL,
                 "response\tcustom_lm_studio\tfalse\t1\toffline-response", blocked("manual", 1)])
    require(actual == expected, f"{folder}: unexpected authentication or request routing {actual}")
    return {"scenes": scenes, "settings": settings(folder, failed), "dispatch": actual}
