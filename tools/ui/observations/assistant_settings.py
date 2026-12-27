"""Assistant settings observations for KindleHF regression tests."""

import hashlib
import re
import zipfile

from ui.check_locale_library import require


CASE = "editors-and-dictionary"
PROVIDER = "provider-form"
PORTRAIT = "assistant.provider-editor"
REPAIR = "assistant.provider-repair"
ASSERTION = "PROVIDER_BUTTON_OCCLUDED_BY_KEYBOARD"
LANDSCAPE = "paperwhite12-landscape"
PROVIDER_SCENES = {
    "provider-empty": ("Add Custom Provider", "keyboard add", "add", ["notice\tProvider name is required"]),
    "provider-filled": ("Add Custom Provider", "keyboard field1 field2 field3 add", "add",
                        ["notice\tAdded provider: Offline Provider"]),
    "provider-edit": ("Edit: Offline Provider", "keyboard field1 field2 field3 save", "save",
                      ["notice\tUpdated: Offline Provider"]),
}
EDITOR_SCENES = {
    "dictionary-before": ("Dictionary Popup (1 enabled)", "toggle", "toggle", ["action\tdictionary\ttrue"]),
    "dictionary-after": ("Dictionary Popup (0 enabled)", "updated", None, ["toggled\tdictionary\t1"]),
    "behavior-list": ("Manage Behaviors", "create", "create", []),
    "behavior-name": ("New Behavior - Name", "field next", "next", []),
    "behavior-blank": ("New Behavior - Content", "load", "load", []),
    "templates": ("Load Built-in Behavior", "choose", "choose", ["template\tClaude Style (Full) (~1098 tokens)"]),
    "behavior-body": ("New Behavior - Content", "field save", "save",
                      ["notice\tCreated: Brief notes", "listed\tBrief notes\t1"]),
    "domain-list": ("Manage Domains", "create", "create", []),
    "domain-name": ("New Domain - Name", "field next", "next", []),
    "domain-body": ("New Domain - Context", "field save", "save",
                    ["notice\tCreated: Harbour", "listed\tHarbour\t1"]),
}
SNAPSHOTS = ("initial", "invalid", "provider", "edited", "dictionary", "behavior", "domain")


def settings(folder, case):
    # Check every byte after the temporary filename, including unrelated settings.
    snapshots = {}
    header = None
    for name in SNAPSHOTS[:4] if case == PROVIDER else SNAPSHOTS[3:]:
        first, body = (folder / (name + ".lua")).read_text().split("\n", 1)
        require(re.fullmatch(r"-- /.*/profile/settings/koassistant_settings\.lua", first)
                and header in (None, first) and body.startswith("return {\n"), f"{name}: wrong settings snapshot")
        header, snapshots[name] = first, body

    def insert(before, after, anchor, extra):
        require(snapshots[before].count(anchor) == 1
                and snapshots[after] == snapshots[before].replace(anchor, extra + anchor),
                f"{before} → {after}: incorrect settings delta")

    if case == PROVIDER:
        first = snapshots["initial"]
        require(first == snapshots["invalid"] and '["custom_providers"]' not in first, "Invalid form changed settings")
        insert("initial", "provider", '        ["gesture_actions"]', '''        ["custom_providers"] = {
            [1] = {
                ["api_key_required"] = true,
                ["base_url"] = "http://127.0.0.1:1234/v1/chat/completions",
                ["default_model"] = "fixture-model",
                ["id"] = "custom_offline_provider",
                ["name"] = "Offline Provider",
            },
        },
''')
        require(snapshots["provider"].replace('"fixture-model"', '"edited-model"') == snapshots["edited"],
                "Editing the provider changed more than its model")
    else:
        edited = snapshots["edited"]
        require('["dictionary_popup_actions"]' not in edited and '["custom_behaviors"]' not in edited
                and '["custom_domains"]' not in edited and '["default_model"] = "edited-model"' in edited,
                "Unexpected initial editor state")
        dismissed = '    ["_dismissed_dictionary_popup_actions"] = {\n        [1] = "dictionary",\n    },\n'
        actions = '    ["dictionary_popup_actions"] = {},\n'
        require(snapshots["dictionary"] == edited.replace("return {\n", "return {\n" + dismissed, 1)
                .replace('    ["features"]', actions + '    ["features"]'), "Wrong dismissed dictionary action")
        content = "Answer briefly. Сохрани заголовок. " + "One short example. " * 12 + "End."
        insert("dictionary", "behavior", '        ["custom_providers"]', '''        ["custom_behaviors"] = {
            [1] = {
                ["id"] = "custom_1",
                ["name"] = "Brief notes",
                ["text"] = "%s",
            },
        },
''' % content)
        insert("behavior", "domain", '        ["custom_providers"]', '''        ["custom_domains"] = {
            [1] = {
                ["context"] = "Use nautical terms. Порт и навигация.",
                ["id"] = "custom_1",
                ["name"] = "Harbour",
            },
        },
''')
    return {name: hashlib.sha256(body.encode()).hexdigest() for name, body in snapshots.items()}


def observe(folder, case, size, archive, failed):
    from PIL import Image, ImageChops

    groups = {}
    for line in (folder / "configuration.tsv").read_text().splitlines():
        row = line.split("\t")
        if row[0] == "scene":
            require(len(row) == 3 and row[1] not in groups, "Invalid or duplicate scene")
            scene = groups[row[1]] = {"title": row[2], "boxes": {}, "taps": [], "events": []}
        elif row[0] == "box":
            require(groups and len(row) == 6 and row[1] not in scene["boxes"], "Invalid or duplicate box")
            x, y, w, h = map(int, row[2:])
            require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
                    f"{folder}: out-of-bounds {line}")
            scene["boxes"][row[1]] = [x, y, x + w, y + h]
        elif row[0] == "tap":
            require(groups and len(row) == 4, "Invalid gesture")
            scene["taps"].append(row[1:])
        else:
            require(groups, "Missing initial scene")
            scene["events"].append(line)
    # The editors start with the actual saved provider settings.
    complete = (*PROVIDER_SCENES, *EDITOR_SCENES)
    require(tuple(groups) == complete or (case == PROVIDER and tuple(groups) == tuple(PROVIDER_SCENES)),
            "Incomplete or reordered scenes")
    specs = PROVIDER_SCENES if case == PROVIDER else EDITOR_SCENES
    results = {}
    for name, (title, names, target, events) in specs.items():
        scene = groups[name]
        boxes = scene["boxes"]
        miss = failed and name == "provider-filled"
        if miss:
            events = ["miss\tadd\t7Offline Provider", *events]
            names += " retry"
        require(scene["title"] == title and scene["events"] == events and tuple(boxes) == ("frame", *names.split()),
                f"{folder}/{name}: control, title, routing or state changed")
        left, top, right, bottom = boxes["frame"]
        edge = top
        taps = []
        for control in names.split():
            x, y, r, b = boxes[control]
            if control == "keyboard":
                require((x, r, b) == (0, size[0], size[1]), "Keyboard not docked")
                continue
            if control == "retry":
                require(boxes[control] == boxes["add"], "Retry did not target Add")
            else:
                require(left <= x < r <= right and edge <= y < b <= bottom, f"{name}: overlap or clipping")
                edge = b
            if control == target or control == "retry":
                low = name in ("provider-filled", "provider-edit") and control != "retry"
                taps.append([control, str((x + r) // 2), str(b - 1 if low else (y + b) // 2)])
        require(scene["taps"] == taps, f"{name}: wrong hit coordinates")
        with Image.open(folder / (name + ".png")) as image:
            require(image.format == "PNG" and image.size == size, f"{name}: invalid screenshot")
            frame = image.convert("RGB")
        scene["pixels"] = hashlib.sha256(frame.tobytes()).hexdigest()
        for control, box in boxes.items():
            dark, light = frame.crop(box).convert("L").getextrema()
            require(dark < 195 and light > 220, f"{name}/{control}: empty control")
        if case == PROVIDER:
            keyboard = boxes["keyboard"]
            scene["keyboard_pixels"] = hashlib.sha256(frame.crop(keyboard).tobytes()).hexdigest()
            x, y, r, b = boxes[target]
            clearance = keyboard[1] - b
            scene["clearance"] = clearance
            if failed and name != "provider-edit":
                require(clearance == -31 and bottom - keyboard[1] == 40, "Unexpected baseline keyboard overlap")
            else:
                require(clearance >= 0 and bottom <= keyboard[1], f"{name}: action under keyboard")
                ink = ImageChops.invert(frame.crop((x, y, r, b)).convert("L")).point(lambda p: 255 if p > 120 else 0)
                bounds = ink.getbbox()
                require(bounds and min(bounds[0], bounds[1], ink.width-bounds[2], ink.height-bounds[3]) > 0,
                        f"{name}: clipped action label")
                scene["ink"] = list(bounds)
        results[name] = scene
    require(len({s["pixels"] for s in results.values()}) == len(specs), f"{case}: repeated screenshot")
    if case == CASE:
        with zipfile.ZipFile(archive) as package:
            template = package.read("koreader/plugins/koassistant.koplugin/prompts/behaviors/full.md")
        require((folder / "loaded-template.txt").read_bytes() == template.split(b"-->", 1)[-1].strip(),
                "The editor did not load the packaged template")
    return {"scenes": results, "settings": settings(folder, case)}
