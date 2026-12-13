"""Restore the stock START slipgate's regular miptex sequence."""

def append_slipgate_frames(textures, referenced_ids):
    names = {texture.name.lower(): index for index, texture in enumerate(textures)}
    expected_names = [f"+{frame}slip" for frame in range(7)]
    if any(name not in names for name in expected_names):
        raise ValueError("START slipgate lacks its complete authored miptex sequence")
    source_ids = tuple(names[name] for name in expected_names)
    if source_ids[0] not in referenced_ids:
        raise ValueError("START world does not reference its stock slipgate base")
    if any((textures[index].width, textures[index].height, len(textures[index].pixels)) != (64, 64, 4096)
           for index in source_ids):
        raise ValueError("START slipgate frames must retain their stock miptex dimensions")
    return [*referenced_ids, *(index for index in source_ids if index not in referenced_ids)], source_ids
