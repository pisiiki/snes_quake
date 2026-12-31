#pragma once

#include "textured_live.hpp"

namespace quake_bsp_reference {

unsigned packed_mip_level(std::span<const TexturedViewVertex> clipped, const TextureInfo& axes);
std::vector<unsigned> source_mip_levels(const ReferenceFrame& frame, const SourceWorld& world);

// Observe the opaque world plane before actors, weapons and presentation.
Json inspect_mip_demand(const PackedTextureRaster& frame, const SourceWorld& world, const Camera& camera);
void test_mip_demand();

} // namespace quake_bsp_reference
