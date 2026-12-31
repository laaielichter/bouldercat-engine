"""Recipes for the materials that most games need. Another seed gives another one of the same kind."""

from __future__ import annotations

from typing import Any

Layer = dict[str, Any]


def _kind(what: str, meters: float, *layers: Layer) -> tuple[str, dict[str, Any]]:
    return what, {"meters": meters, "layers": list(layers)}


def _dirt(cells: int, *colors: str, **more: Any) -> Layer:
    return {"cells": cells, "colors": list(colors), **more}


# All lengths are in meters. The seed changes where things are, not what they are.
KINDS: dict[str, tuple[str, dict[str, Any]]] = {
    # Ground
    "grass": _kind(
        "a lawn from above", 2.0,
        _dirt(4, "#2f3a16", "#46521f", rough=[0.95, 1.0], **{"raise": 0.01}),
        {"shape": "blades", "count": 9000, "length": [0.05, 0.13], "width": 0.007, "curl": 0.9, "colors": ["#2c4214", "#47661f", "#6b8a2f", "#93a94a"], "vary": 0.35, "contrast": 1.1, "raise": 0.03, "rough": [0.95, 0.75]},
        {"cells": 2, "octaves": 3, "shade": 0.12}),
    "dirt": _kind(
        "dry earth with small stones", 2.0,
        _dirt(4, "#4a3423", "#6b4d33", "#86664a", octaves=7, gain=0.6, rough=[0.95, 1.0], **{"raise": 0.05}),
        {"cells": 32, "shade": 0.15, "raise": 0.006},
        {"shape": "spots", "count": 260, "width": [0.012, 0.055], "bumpy": 0.5, "colors": ["#5d4a3a", "#8d7862", "#a89680"], "vary": 0.6, "raise": 0.022, "rough": 0.9}),
    "mud": _kind(
        "wet earth with puddles", 3.0,
        _dirt(8, "#2f2117", "#46321f", "#5a432b", octaves=6, gain=0.55, rough=[0.45, 0.75], **{"raise": 0.07}),
        {"cells": 32, "octaves": 4, "raise": 0.014, "shade": 0.12},
        {"shape": "plain", "where": {"low": 0.4, "soft": 0.05}, "colors": ["#2a2018"], "amount": 0.75, "rough": 0.06}),
    "sand": _kind(
        "a beach with ripples of the wind", 2.0,
        _dirt(4, "#c9ab78", "#d9bf8f", "#e6d0a4", octaves=4, rough=[0.9, 1.0], **{"raise": 0.02}),
        {"shape": "waves", "count": 14, "bend": 0.12, "bend_cells": 4, "sharp": 1.6, "raise": 0.012, "shade": 0.07},
        {"cells": 128, "octaves": 2, "shade": 0.08, "raise": 0.0015}),
    "gravel": _kind(
        "a path of small stones", 1.2,
        _dirt(8, "#3d3833", "#5a534c", rough=1.0),
        {"shape": "spots", "count": 6500, "width": [0.02, 0.05], "bumpy": 0.5, "colors": ["#5c5751", "#7f7a72", "#9c958a", "#b7afa2"], "vary": 0.9, "contrast": 0.5, "raise": 0.03, "rough": [0.95, 0.8]},
        {"cells": 64, "octaves": 3, "shade": 0.1, "raise": 0.0015}),
    "rock": _kind(
        "a bare cliff", 4.0,
        {"shape": "ridges", "cells": [4, 8], "octaves": 7, "gain": 0.55, "colors": ["#857d72", "#756e64", "#5f5950"], "raise": -0.13, "rough": [0.85, 1.0]},
        {"shape": "cells", "cells": [5, 7], "jitter": 1.0, "gap": 0.0, "round": 0.35, "bend": 0.3, "bend_cells": 8, "shade": 0.1, "vary": 0.6, "raise": 0.07},
        {"shape": "cracks", "cells": [6, 9], "jitter": 1.0, "gap": 0.012, "soft": 0.03, "bend": 0.22, "bend_cells": 8, "colors": ["#3b3630"], "amount": 0.75, "raise": -0.05, "where": {"noise": 4, "from": 0.4, "to": 0.65}},
        {"cells": 32, "octaves": 5, "gain": 0.6, "shade": 0.22, "raise": 0.02},
        {"cells": 4, "octaves": 4, "colors": ["#8f8468"], "where": {"high": 0.35, "soft": 0.4}, "amount": 0.4}),
    "snow": _kind(
        "fresh snow with soft waves", 3.0,
        _dirt(4, "#ccd8e6", "#dbe4ee", "#e8eef4", octaves=4, gain=0.35, rough=[0.75, 0.9], **{"raise": 0.05}),
        {"cells": 128, "octaves": 2, "raise": 0.003, "shade": 0.03}),
    "ice": _kind(
        "a frozen lake with cracks", 3.0,
        _dirt(2, "#7fb0c9", "#a4cddf", "#cfe7f0", octaves=6, rough=[0.05, 0.16]),
        {"shape": "cracks", "cells": 4, "jitter": 1.0, "gap": 0.014, "bend": 0.12, "colors": ["#eef8fc"], "amount": 0.85, "rough": 0.5, "raise": -0.004},
        {"shape": "cracks", "cells": 11, "jitter": 1.0, "gap": 0.006, "bend": 0.08, "colors": ["#e2f2f8"], "amount": 0.5, "rough": 0.35, "where": {"noise": 4, "from": 0.45, "to": 0.7}}),
    "moss": _kind(
        "soft moss, as on old stones", 1.0,
        _dirt(4, "#28330f", "#3f4f18", rough=1.0, octaves=3, **{"raise": 0.03}),
        {"shape": "spots", "count": 2400, "width": [0.015, 0.05], "bumpy": 0.7, "colors": ["#3a4a15", "#5a6e20", "#7e8f33"], "vary": 0.4, "raise": 0.014, "rough": 1.0},
        {"cells": 64, "octaves": 3, "raise": 0.004, "shade": 0.22}),
    "leaves": _kind(
        "the floor of a forest in autumn", 1.5,
        _dirt(8, "#2b2016", "#46331f", rough=1.0, **{"raise": 0.01}),
        {"shape": "blades", "count": 260, "length": [0.08, 0.25], "width": 0.005, "curl": 0.3, "colors": ["#3a2a1c", "#5d4630"], "vary": 0.3, "raise": 0.01, "rough": 0.9},
        {"shape": "spots", "count": 900, "width": [0.04, 0.11], "bumpy": 0.75, "flat": 0.9, "colors": ["#5e3517", "#8a4a1a", "#b06a22", "#c99034", "#7a5a2c"], "vary": 1.0, "contrast": 0.25, "raise": 0.012, "rough": [0.95, 0.65]},
        {"cells": 32, "octaves": 4, "shade": 0.18}),
    "lava": _kind(
        "a black crust with fire below it", 3.0,
        _dirt(4, "#ff5a08", "#ffb020", glow="#ff7a14", rough=0.6, contrast=1.6),
        {"shape": "cells", "cells": 5, "jitter": 1.0, "gap": 0.07, "round": 0.18, "bend": 0.16, "colors": ["#241814", "#17110f"], "raise": 0.1, "rough": 0.9},
        {"cells": 16, "octaves": 5, "raise": 0.02, "shade": 0.3}),
    # Walls and floors
    "brick": _kind(
        "a wall of red bricks", 1.76,
        _dirt(32, "#8f877b", "#aaa294", rough=1.0, octaves=3, **{"raise": 0.003}),
        {"shape": "bricks", "cells": [8, 24], "gap": 0.011, "round": 0.006, "tilt": 0.25, "bend": 0.002, "bend_cells": 32, "colors": ["#5e2a1d", "#7d3a28", "#93492f", "#a65c3d"], "contrast": 0.15, "vary": 0.9, "raise": 0.009, "rough": [0.9, 0.8]},
        {"cells": 32, "octaves": 4, "apart": True, "shade": 0.16, "raise": 0.0022},
        {"cells": 4, "octaves": 4, "shade": 0.1}),
    "stone_wall": _kind(
        "a wall of rough blocks", 2.4,
        _dirt(32, "#4f4a42", "#6a6459", rough=1.0, octaves=3, **{"raise": 0.004}),
        {"shape": "bricks", "cells": [5, 9], "uneven": 0.6, "gap": 0.02, "round": 0.035, "tilt": 0.3, "bend": 0.018, "bend_cells": 16, "colors": ["#66625a", "#817b70", "#989184", "#a89f8d"], "contrast": 0.2, "vary": 0.8, "raise": 0.035, "rough": 0.9},
        {"cells": 16, "octaves": 6, "gain": 0.6, "apart": True, "shade": 0.17, "raise": 0.012}),
    "cobblestone": _kind(
        "an old street of round stones", 1.6,
        _dirt(32, "#3f3a33", "#5a5348", rough=1.0, octaves=3, **{"raise": 0.004}),
        {"shape": "cells", "cells": 10, "jitter": 0.55, "gap": 0.014, "round": 0.045, "colors": ["#5d5a56", "#77736d", "#8f8a82"], "contrast": 0.35, "vary": 0.8, "raise": 0.032, "rough": [0.9, 0.7]},
        {"cells": 32, "octaves": 4, "apart": True, "shade": 0.14, "raise": 0.0025}),
    "tiles": _kind(
        "shiny tiles, as in a bathroom", 1.2,
        _dirt(64, "#8d8d88", "#a3a39d", rough=0.95, octaves=2),
        {"shape": "bricks", "cells": [8, 8], "shift": 0.0, "gap": 0.005, "round": 0.004, "tilt": 0.05, "colors": ["#dfe6e6", "#e9eeee", "#f3f6f5"], "contrast": 0.1, "vary": 0.6, "raise": 0.003, "rough": 0.12},
        {"cells": 8, "octaves": 3, "apart": True, "shade": 0.02, "raise": 0.0004}),
    "marble": _kind(
        "polished stone with veins", 2.0,
        _dirt(4, "#cfccc6", "#dddad5", "#e6e4e0", octaves=5, rough=[0.12, 0.2]),
        {"shape": "cracks", "cells": 3, "jitter": 1.0, "gap": 0.07, "soft": 0.09, "bend": 0.35, "bend_cells": 4, "colors": ["#8b8c92"], "amount": 0.4, "where": {"noise": 4, "from": 0.3, "to": 0.75}},
        {"shape": "cracks", "cells": 4, "jitter": 1.0, "gap": 0.006, "soft": 0.012, "bend": 0.3, "bend_cells": 4, "colors": ["#66676e"], "amount": 0.7, "where": {"noise": 4, "from": 0.35, "to": 0.65}},
        {"shape": "cracks", "cells": 7, "jitter": 1.0, "gap": 0.004, "soft": 0.01, "bend": 0.2, "bend_cells": 8, "colors": ["#8d8578"], "amount": 0.5, "where": {"noise": 8, "from": 0.45, "to": 0.7}}),
    "concrete": _kind(
        "a bare wall of concrete", 3.0,
        _dirt(4, "#85837e", "#96948f", "#a5a39d", octaves=7, gain=0.55, rough=[0.8, 0.95], **{"raise": 0.006}),
        {"cells": 128, "octaves": 2, "shade": 0.06, "raise": 0.0015},
        {"shape": "spots", "count": 160, "width": [0.006, 0.022], "colors": ["#5c5a56"], "raise": -0.008},
        {"cells": [16, 1], "octaves": 4, "shade": 0.06}),
    "plaster": _kind(
        "a wall that was plastered by hand", 2.0,
        _dirt(4, "#d8cdb8", "#e6dcc9", "#efe7d6", octaves=5, rough=0.95),
        {"shape": "blades", "count": 700, "length": [0.1, 0.35], "width": 0.035, "curl": 0.8, "raise": 0.004, "shade": 0.03},
        {"cells": 64, "octaves": 3, "raise": 0.002, "shade": 0.03}),
    "asphalt": _kind(
        "a road", 2.0,
        _dirt(4, "#2e2e30", "#3a3a3c", octaves=5, rough=[0.85, 0.95]),
        {"shape": "spots", "count": 9000, "width": [0.007, 0.02], "bumpy": 0.5, "colors": ["#2c2c2e", "#414143", "#5a5a5b", "#77756f"], "vary": 1.0, "contrast": 0.2, "raise": 0.004, "rough": [0.95, 0.8]},
        {"cells": 4, "octaves": 3, "shade": 0.08}),
    "roof": _kind(
        "roof tiles in rows that lie over each other", 2.0,
        _dirt(8, "#3b1e15", rough=1.0),
        {"shape": "bricks", "cells": [10, 8], "gap": 0.008, "round": 0.02, "tilt": 0.15, "colors": ["#7b3b25", "#98492d", "#b05c3a"], "contrast": 0.2, "vary": 0.9, "raise": 0.012, "rough": 0.85},
        {"shape": "steps", "count": 8, "raise": 0.05, "shade": 0.12},
        {"cells": 32, "octaves": 4, "apart": True, "shade": 0.12, "raise": 0.002}),
    # Wood
    "wood": _kind(
        "smooth wood with its grain", 1.0,
        {"shape": "waves", "count": 9, "bend": 0.16, "bend_cells": [2, 8], "sharp": 1.5, "colors": ["#80532e", "#94623a", "#a5734a"], "rough": [0.65, 0.5]},
        {"shape": "waves", "count": 31, "bend": 0.16, "bend_cells": [2, 8], "shade": 0.07},
        {"cells": [2, 64], "octaves": 3, "shade": 0.2, "raise": 0.0008},
        {"cells": [4, 128], "octaves": 2, "colors": ["#5a3519"], "where": {"noise": [4, 128], "from": 0.62, "to": 0.8, "octaves": 2}, "amount": 0.45, "raise": -0.0008}),
    "planks": _kind(
        "a floor of boards", 2.0,
        _dirt(8, "#1d130b", rough=1.0),
        {"shape": "bricks", "cells": [2, 12], "shift": 0.37, "uneven": 0.5, "gap": 0.005, "round": 0.004, "tilt": 0.2, "colors": ["#6d4527", "#835634", "#9a6a43"], "contrast": 0.1, "vary": 0.9, "raise": 0.006, "rough": 0.65},
        {"shape": "waves", "count": 40, "bend": 0.07, "bend_cells": [1, 8], "apart": True, "shade": 0.1},
        {"cells": [2, 64], "octaves": 4, "apart": True, "shade": 0.24, "raise": 0.001, "rough": [0.8, 0.55]}),
    "bark": _kind(
        "the skin of a tree", 1.0,
        {"shape": "ridges", "cells": [16, 2], "octaves": 5, "gain": 0.55, "colors": ["#80705d", "#5c4a39", "#33261c"], "raise": -0.045, "rough": 1.0, "contrast": 1.2},
        {"shape": "cracks", "cells": [9, 5], "jitter": 1.0, "gap": 0.01, "soft": 0.02, "bend": 0.05, "bend_cells": [8, 4], "colors": ["#241a13"], "amount": 0.7, "raise": -0.015, "where": {"noise": 8, "from": 0.35, "to": 0.6}},
        {"cells": [64, 8], "octaves": 3, "shade": 0.2, "raise": 0.004}),
    # Metal
    "metal": _kind(
        "brushed steel", 1.0,
        _dirt(2, "#9a9da1", "#aaadb0", octaves=3, rough=0.35, metal=1.0),
        {"cells": [1, 256], "octaves": 1, "shade": 0.09, "raise": 0.00006, "rough": [0.28, 0.45]},
        {"cells": [2, 64], "octaves": 2, "shade": 0.06}),
    "rust": _kind(
        "iron that was left in the rain", 2.0,
        _dirt(8, "#6d6f70", "#85888a", octaves=6, rough=[0.4, 0.55], metal=1.0),
        {"cells": 16, "octaves": 5, "gain": 0.6, "colors": ["#3d1c0e", "#6e3414", "#9a4f1c", "#b8692c"], "where": {"noise": 8, "from": 0.42, "to": 0.54, "octaves": 6}, "raise": 0.004, "rough": 0.95, "metal": 0.0}),
    "plates": _kind(
        "steel plates with rivets, as in a space ship", 2.0,
        _dirt(8, "#25282b", rough=0.8, metal=1.0),
        {"shape": "bricks", "cells": [2, 4], "shift": 0.5, "gap": 0.014, "round": 0.008, "colors": ["#5d646b", "#6f767d", "#808890"], "contrast": 0.1, "vary": 0.7, "raise": 0.01, "rough": 0.42, "metal": 1.0},
        {"shape": "spots", "cells": [16, 32], "width": 0.022, "bumpy": 0.0, "where": {"rim": 0.09}, "raise": 0.006, "colors": ["#8b9299"], "rough": 0.35},
        {"cells": 8, "octaves": 6, "apart": True, "shade": 0.1, "rough": [0.32, 0.62]},
        {"shape": "blades", "count": 120, "length": [0.05, 0.4], "width": 0.002, "curl": 0.1, "colors": ["#a9b0b6"], "amount": 0.35, "raise": -0.0004}),
    # Soft
    "fabric": _kind(
        "woven cloth", 0.25,
        {"shape": "weave", "cells": 48, "colors": ["#28405f", "#3b5a80", "#5577a0"], "vary": 0.25, "raise": 0.0022, "rough": 1.0},
        {"cells": 64, "octaves": 3, "shade": 0.12}),
    "leather": _kind(
        "brown leather", 0.4,
        {"shape": "cells", "cells": 40, "jitter": 1.0, "gap": 0.0008, "round": 0.004, "colors": ["#3a2114", "#573420", "#6b432b"], "vary": 0.15, "raise": 0.0012, "rough": [0.75, 0.5]},
        {"cells": 4, "octaves": 5, "shade": 0.18, "raise": 0.001}),
}
