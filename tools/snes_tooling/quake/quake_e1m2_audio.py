"""Spatial sounds for the castle, compiled from the local shareware map."""

from struct import pack

AMBIENT_TRACKS = {90: "ambience/fire1.wav", 91: "ambience/drip1.wav",
                  92: "ambience/swamp1.wav", 93: "ambience/swamp2.wav"}
EMITTERS = {"light_flame_small_yellow": 90, "light_torch_small_walltorch": 90,
            "ambient_drip": 91, "ambient_swamp1": 92, "ambient_swamp2": 93}
CASTLE_TRACKS = {
    73: "weapons/bounce.wav",
    **{73 + i: f"player/pain{i}.wav" for i in range(1, 7)},
    **{79 + i: f"player/death{i}.wav" for i in range(1, 6)},
    85: "player/h2odeath.wav", 86: "player/gib.wav", 87: "doors/drclos4.wav",
    88: "plats/train1.wav", 89: "plats/train2.wav",
    **AMBIENT_TRACKS,
}


def castle_emitters(entities, hull_origin):
    """Use the same Q3 frame as the player edict. The reference uses world units."""
    data = bytearray()
    emitters = []
    for entity in entities:
        track = EMITTERS.get(entity["classname"])
        if track is None:
            continue
        origin = tuple(map(float, entity["origin"].split()))
        position = [round((a - b) * 8) for a, b in zip(origin, hull_origin, strict=True)]
        data.extend(pack("<3hH", *position, track))
        emitters.append(dict(origin=origin, sound=AMBIENT_TRACKS[track]))
    return bytes(data), emitters


DOOR_SOUNDS = {0: (0, 0), 1: (44, 87), 3: (42, 43)}
MOVER_SAMPLES = {0: "", 255: "buttons/switch21.wav", 42: "doors/stndr1.wav", 43: "doors/stndr2.wav",
                 44: "doors/doormv1.wav", **{i: CASTLE_TRACKS[i] for i in (87, 88, 89)}}


def castle_mover_cues(entities, machinery, models, hull_origin):
    """Emit committed-trip start and stop cues for the grouped castle movers."""
    brushes = {e["model"]: e for e in entities if e.get("model", "").startswith("*")}
    grouped = {i for group in machinery["groups"] for i in group["movers"]}
    data = bytearray()
    for i, mover in enumerate(machinery["movers"]):
        model = mover["inlineModel"]
        entity = brushes[f"*{model}"]
        start = stop = 0
        if i in grouped:
            if entity["classname"] == "func_button":
                start = 255  # Resident switch21 sample on the auxiliary SPC port.
            elif entity["classname"] == "func_train":
                start, stop = 88, 89
            else:
                start, stop = DOOR_SOUNDS[int(entity.get("sounds", 0))]
            if model in (39, 49):
                start = 0  # The silver key pickup or unlock already owns this onset.
        bounds = models[model]
        center = [(bounds[j] + bounds[j + 3]) / 2 for j in range(3)]
        position = [round((a - b) * 8) for a, b in zip(center, hull_origin, strict=True)]
        data.extend(pack("<3hBB", *position, start, stop))
        if start or stop:
            mover["audio"] = dict(start=MOVER_SAMPLES[start], stop=MOVER_SAMPLES[stop], origin=center)
    return bytes(data)
