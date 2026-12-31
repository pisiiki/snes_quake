#pragma once

#include "world.hpp"
#include "geometry.hpp"
#include "textured_live.hpp"

namespace quake_bsp_reference {

inline constexpr std::size_t kBrushRomBankBytes = 0x8000;

bool run_packed_brush_coordinate_self_test();

// Precombined grids use every six-bit level. Zero addresses Quake's
// brightest, non-identity colormap row; it is not a missing-sample sentinel.
inline std::uint8_t checked_packed_brush_lightmap_level(std::uint8_t level)
{
    if (level > 63)
        fail("QBSA brush lightmap level escapes 0..63");
    return level;
}

struct PackedBrushSection
{
    std::string name;
    std::vector<std::uint8_t> bytes;
    std::uint8_t bank{};
    std::uint16_t address{};
    std::uint8_t record_bytes{};
    std::uint16_t record_count{};
};

struct PackedBrushVariant
{
    std::uint8_t inline_model{};
    std::int16_t origin_x_q3{};
    std::int16_t origin_y_q3{};
    std::int16_t origin_z_q3{};
    std::uint16_t first_bucket{};
    std::uint16_t bucket_count{};
    std::array<std::int16_t, 3> bounds_center_q2{};
    std::array<std::uint16_t, 3> bounds_extent_q2{};
    std::int16_t rise_from_bottom_q2{};
};

struct PackedBrushBucket
{
    std::uint16_t leaf{};
    std::uint16_t first_fragment{};
    std::uint8_t fragment_count{};
    bool solid{};
    std::uint16_t parent_node{};
};

struct PackedBrushFragment
{
    std::uint16_t packed_face{};
    std::uint32_t first_vertex{};
    std::uint8_t vertex_count{};
};

struct PackedBrushFace
{
    std::uint16_t source_face{};
    std::uint16_t texinfo{};
    std::uint16_t packed_face{};
    std::uint16_t base_texture{};
    std::int8_t s_axis{};
    std::int8_t t_axis{};
    std::int16_t s_offset{};
    std::int16_t t_offset{};
    std::uint8_t inline_model{};
    std::uint8_t local_face{};
    std::uint8_t side{};
};

struct PackedBrushEntity
{
    std::uint16_t entity{};
    std::uint8_t inline_model{};
    std::uint16_t variant_count{};
    std::uint16_t first_variant{};
};

struct PackedBrushStaticVariant
{
    std::uint16_t entity{};
    std::uint16_t geometry_variant{};
};

struct PackedBrushExternalStaticVariant
{
    std::uint16_t entity{};
    std::uint16_t geometry_variant{};
    std::uint8_t slot{};
};

struct PackedBrushActiveGeometry
{
    std::uint8_t slot{};
    std::uint16_t geometry{};
};

struct PackedBrushLink
{
    std::uint16_t fragment{};
    std::uint16_t prior_head{};
    std::uint8_t slot{};
};

struct PackedBrushDirectFragment
{
    std::uint16_t geometry{};
    std::uint16_t fragment{};
    std::uint8_t slot{};
};

enum class PackedBrushTokenKind {
    world,
    leaf_marker,
    brush,
};

struct PackedBrushToken
{
    PackedBrushTokenKind kind{};
    std::uint16_t value{};
};

struct PackedBrushVisualState
{
    std::vector<std::pair<std::uint8_t, std::uint16_t>> transforms;
    std::vector<std::array<std::uint8_t, 3>> textures;
};

// A translation-only inline entity may select a local QBSE variant independently.
struct PackedBrushInlineVariant
{
    std::uint16_t entity{};
    std::uint16_t local_variant{};
};

struct PackedBrushAssets
{
    std::uint16_t leaf_count{};
    std::size_t external_entity_slot_first{};
    std::size_t external_active_row_bytes{};
    std::vector<PackedBrushSection> sections;
    std::vector<PackedBrushVariant> variants;
    std::vector<PackedBrushBucket> buckets;
    std::vector<PackedBrushFragment> fragments;
    std::vector<PackedBrushFace> faces;
    std::map<std::size_t, std::string> texture_names;
    std::multimap<std::string, MipTexture> preview_sources;
    void bind_previews(std::span<const MipTexture> textures);
    std::map<std::uint16_t, SourceFace> switched_light_sources;
    std::vector<PackedPlane> face_planes;
    std::vector<PackedVertex> vertices;
    std::vector<std::uint8_t> relative_vertex_model;
    std::vector<PackedBrushEntity> entities;
    std::vector<PackedBrushStaticVariant> static_variants;
    std::vector<PackedBrushExternalStaticVariant> external_static_variants;
    std::vector<PackedBrushLink> links;
    std::vector<PackedBrushToken> tokens;
    std::vector<std::uint16_t> active_geometry_by_slot;
};

PackedBrushAssets load_packed_brush_assets(const fs::path& data_dir, const BspData* bsp = nullptr,
                                            std::span<const std::uint8_t> pak = {});

std::uint16_t packed_brush_visual_state_at_pose(const PackedBrushAssets& assets, std::size_t pose);
PackedBrushInlineVariant
packed_brush_inline_variant_at_pose(const PackedBrushAssets& assets, std::size_t pose, std::uint16_t entity);

struct PackedBrushGroupRecord
{
    std::uint16_t leaf{};
    int admitted_fragments{};
    int projected_vertices{};
    int scan_rows{};
    int spans{};
    int max_row_candidates{};
    int max_pixel_candidates{};
};

struct PackedBrushGroupBounds
{
    int groups{};
    int max_admitted_fragments{};
    std::uint16_t admitted_group{0xffff};
    int max_projected_vertices{};
    std::uint16_t projected_group{0xffff};
    int max_scan_rows{};
    std::uint16_t scan_rows_group{0xffff};
    int max_row_candidates{};
    std::uint16_t row_group{0xffff};
    int row{-1};
    int max_pixel_candidates{};
    std::uint16_t pixel_group{0xffff};
    int pixel{-1};
    std::vector<PackedBrushGroupRecord> records;
};

PackedBrushGroupBounds packed_brush_group_bounds(const PackedTextureRaster& raster);

struct PackedBrushOrderingRecord
{
    std::uint16_t leaf{};
    int overlap_pixels{};
    bool winner_cycle{};
    bool pairwise_cycle{};
    int centroid_mismatch_pixels{};
};

struct PackedBrushOrderingAnalysis
{
    int groups{};
    int overlap_groups{};
    int winner_cycle_groups{};
    int pairwise_cycle_groups{};
    int centroid_mismatch_groups{};
    int centroid_mismatch_pixels{};
    std::vector<PackedBrushOrderingRecord> records;
};

PackedBrushOrderingAnalysis
packed_brush_ordering_analysis(const PackedTextureRaster& raster, const PackedBrushGroupBounds& bounds);

struct LiveBrushAnimation
{
    double seconds{};
    std::span<const std::uint8_t> pressed_buttons;
};

PackedTextureRaster render_packed_brush_pipeline(
    SourceWorld world,
    const PacketSelection& packet,
    const Camera& camera,
    std::uint16_t visual_state,
    const fs::path& data_dir,
    PackedBrushAssets assets,
    TextureRasterMode mode = TextureRasterMode::projective_block8,
    double surface_time = 0.0,
    bool external_bsp_enabled = true,
    std::optional<std::size_t> camera_source_pose = std::nullopt,
    bool include_static_brushes = true,
    std::optional<std::span<const std::uint16_t>> live_external_entities = std::nullopt,
    std::span<const PackedBrushInlineVariant> live_inline_variants = {},
    std::span<const std::uint8_t> authored_visibility = {},
    std::span<const std::uint8_t> face_colors = {},
    const LiveBrushAnimation* animation = nullptr
);

PackedTextureRaster render_direct_qbsf_brush_authority(
    SourceWorld world,
    const PacketSelection& packet,
    const Camera& camera,
    std::uint16_t visual_state,
    const fs::path& data_dir,
    const PackedBrushAssets& assets
);

} // namespace quake_bsp_reference
