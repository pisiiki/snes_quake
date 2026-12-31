#include "tests_reports.hpp"
#include "frame_textures.hpp"
#include "gameplay.hpp"
#include "world.hpp"
#include "packed_material_chunk_tests.hpp"
#include "particles.hpp"
#include "geometry.hpp"
#include "brushes.hpp"
#include "audio.hpp"
#include "external_models.hpp"
#include "aliases.hpp"
#include "textured_live.hpp"
#include "packed_brushes.hpp"
#include "ordered_replay.hpp"
#include "artifacts_options.hpp"
#include "report.hpp"
#include "alias_tests.hpp"
#include "alias_storage_tests.hpp"
#include "sky_tests.hpp"
#include "turbulence.hpp"

namespace quake_bsp_reference {

namespace {
bool run_surface_visibility_self_test()
{
    SourceWorld world;
    world.origin = {0, 0, 0};
    world.bounds_min = {-64, -64, -64};
    world.bounds_max = {64, 64, 64};
    world.face_count = 2;
    world.visibility_planes = {
        Plane{{-1, 0, 0}, -10},
        Plane{{1, 0, 0}, 10},
    };
    constexpr std::array<FaceColor, 2> colors = {FaceColor{3, 0x43}, FaceColor{6, 0x76}};
    const std::array<Vec3, 4> vertices = {Vec3{10, -64, -64}, Vec3{10, 64, -64}, Vec3{10, 64, 64}, Vec3{10, -64, 64}};
    for (std::uint16_t face = 0; face < 2; ++face)
    {
        for (const auto indices : {std::array<int, 3>{0, 1, 2}, std::array<int, 3>{0, 2, 3}})
        {
            world.triangles.push_back(
                make_test_triangle(vertices[indices[0]], vertices[indices[1]], vertices[indices[2]], face, colors[face])
            );
        }
    }
    const Bvh bvh(world.triangles);
    const auto front = render_reference(world, bvh, {0, 0, 0, 0, 0}, false);
    const auto back = render_reference(world, bvh, {2, 0, 0, 128, 0}, false);
    if (front.hits != kLogicalPixels || front.misses != 0 || front.unique_faces != 1 || front.visible_faces != 1 ||
        back.hits != kLogicalPixels || back.misses != 0 || back.unique_faces != 1 || back.visible_faces != 1 ||
        std::ranges::any_of(front.faces, [](std::uint16_t face) { return face != 0; }) ||
        std::ranges::any_of(back.faces, [](std::uint16_t face) { return face != 1; }))
    {
        return false;
    }
    for (int y = 0; y < kLogicalHeight; ++y)
    {
        for (int x = 0; x < kLogicalWidth; ++x)
        {
            const auto pixel = logical_pixel_index(x, y);
            const auto front_expected = static_cast<std::uint8_t>(((x ^ y) & 1) ? 4 : 3);
            const auto back_expected = static_cast<std::uint8_t>(((x ^ y) & 1) ? 7 : 6);
            if (front.indices[pixel] != front_expected || back.indices[pixel] != back_expected)
            {
                return false;
            }
        }
    }
    auto comparison_frame = front;
    comparison_frame.material_indices = front.indices;
    SnesFrame exact{front.indices, "self-test", 0};
    const auto exact_comparison = compare_frames(comparison_frame, exact, 0);
    if (!exact_comparison.passed || exact_comparison.exact_pixels != kLogicalPixels)
    {
        return false;
    }
    exact.logical[0] = 0;
    const auto hole_comparison = compare_frames(comparison_frame, exact, 0);
    if (hole_comparison.passed || hole_comparison.snes_hole_pixels != 1)
    {
        return false;
    }
    exact.logical[0] = front.indices[0] == 1 ? 2 : 1;
    const auto palette_comparison = compare_frames(comparison_frame, exact, 0);
    if (!palette_comparison.passed || palette_comparison.palette_mismatch_pixels != 1)
    {
        return false;
    }
    return true;
}
} // namespace

namespace {
bool run_bvh_tie_self_test()
{
    std::vector<Triangle> triangles;
    const FaceColor color{3, 0x43};
    for (std::uint16_t index = 0; index < 7; ++index)
    {
        const double x = 1.0 + index;
        triangles.push_back(
            make_test_triangle({x, 2, 2}, {x, 3, 2}, {x, 2, 3}, static_cast<std::uint16_t>(index + 2), color)
        );
    }
    triangles.push_back(make_test_triangle({10, -2, -2}, {10, 2, -2}, {10, 0, 2}, 1, color));
    const double tied_x = 10.0 + kHitTieEpsilon * 0.5;
    triangles.push_back(make_test_triangle({tied_x, -2, -2}, {tied_x, 2, -2}, {tied_x, 0, 2}, 0, color));
    for (std::uint16_t index = 0; index < 7; ++index)
    {
        const double x = 20.0 + index;
        triangles.push_back(
            make_test_triangle({x, 2, 2}, {x, 3, 2}, {x, 2, 3}, static_cast<std::uint16_t>(index + 9), color)
        );
    }
    const Bvh bvh(triangles);
    const std::vector<std::uint8_t> visible_faces(16, 1);
    const auto hit = bvh.nearest({{0, 0, 0}, {1, 0, 0}}, visible_faces);
    return hit.face == 0 && hit.depth > 10.0 && hit.depth - 10.0 < kHitTieEpsilon;
}
} // namespace

namespace {
bool run_painter_rank_self_test()
{
    const FaceColor near_color{3, 0x43};
    const FaceColor far_color{6, 0x76};
    const std::vector<Triangle> triangles = {
        make_test_triangle({5, -2, -2}, {5, 2, -2}, {5, 0, 2}, 0, near_color),
        make_test_triangle({10, -2, -2}, {10, 2, -2}, {10, 0, 2}, 1, far_color),
    };
    const Bvh bvh(triangles);
    const std::array<std::uint8_t, 2> visible = {1, 1};
    const std::array<int, 2> painter_ranks = {0, 1};
    const Ray ray{{0, 0, 0}, {1, 0, 0}};
    const auto nearest = bvh.nearest(ray, visible);
    const auto painter = bvh.painter(ray, visible, painter_ranks);
    return nearest.face == 0 && nearest.depth == 5.0 && painter.face == 1 && painter.depth == 10.0;
}
} // namespace

namespace {
bool run_packet_selection_self_test()
{
    SourceWorld world;
    world.face_count = 3;
    world.drawable_face_mask = {1, 1, 0};
    const FaceColor color{3, 0x43};
    world.triangles = {
        make_test_triangle({5, -2, -2}, {5, 2, -2}, {5, 0, 2}, 0, color),
        make_test_triangle({10, -2, -2}, {10, 2, -2}, {10, 0, 2}, 1, color),
    };
    const std::array<std::uint8_t, 4> valid = {1, 0, 0, 0};
    const auto packet = parse_packet_selection(valid, world);
    if (packet.source_faces != std::vector<std::uint16_t>{1, 0} || packet.painter_ranks != std::vector<int>{1, 0, -1} ||
        packet.triangles.size() != 2)
    {
        return false;
    }
    const auto rejected = [&](std::span<const std::uint8_t> bytes) {
        try
        {
            static_cast<void>(parse_packet_selection(bytes, world));
            return false;
        }
        catch (const std::runtime_error&)
        {
            return true;
        }
    };
    // An explicitly supplied empty packet selects no world geometry. It is
    // different from omitting the packet argument and must never grow a BVH
    // root whose zero count is mistaken for an internal node.
    const auto empty = parse_packet_selection({}, world);
    if (!empty.source_faces.empty() || !empty.triangles.empty() ||
        empty.selected_faces != std::vector<std::uint8_t>{0, 0, 0} ||
        empty.painter_ranks != std::vector<int>{-1, -1, -1})
    {
        return false;
    }
    const Bvh empty_bvh(empty.triangles);
    if (empty_bvh.node_count() != 0)
    {
        return false;
    }
    const Ray oblique{{0, 0, 0}, {1, 1, 1}};
    if (empty_bvh.nearest(oblique, empty.selected_faces).face != kMissFace ||
        empty_bvh.painter(oblique, empty.selected_faces, empty.painter_ranks).face != kMissFace)
    {
        return false;
    }
    const std::array<std::uint8_t, 1> odd = {0};
    const std::array<std::uint8_t, 4> duplicate = {0, 0, 0, 0};
    const std::array<std::uint8_t, 2> escaped = {3, 0};
    const std::array<std::uint8_t, 2> nondrawable = {2, 0};
    return rejected(odd) && rejected(duplicate) && rejected(escaped) && rejected(nondrawable);
}
} // namespace

namespace {
bool run_material_layer_self_test()
{
    SourceWorld world;
    world.face_count = 1;
    world.live_base_colors = {
        static_cast<std::uint8_t>((1 << 4U) | 8),
    };
    world.centroids = {{21, 0, 0}};
    world.live_material_palette[0] = {255, 0, 255};
    for (std::size_t index = 1; index < world.live_material_palette.size(); ++index)
    {
        world.live_material_palette[index] = {
            static_cast<std::uint8_t>(index),
            static_cast<std::uint8_t>(index * 2),
            static_cast<std::uint8_t>(index * 3),
        };
    }

    ReferenceFrame checker;
    checker.faces = {0, 0, 0, 0, kMissFace};
    shade_material_frame(checker, world, {0, 0, 0, 0, 0}, false);
    if (checker.material_indices != std::vector<std::uint8_t>{9, 10, 9, 10, 0})
    {
        return false;
    }
    LiveWindowState state;
    state.legacy_material = true;
    update_live_pixels(state, checker, world);
    if (state.pixels != std::vector<std::uint32_t>{0x09121b, 0x0a141e, 0x09121b, 0x0a141e, 0xff00ff})
    {
        return false;
    }
    auto flat = checker;
    shade_material_frame(flat, world, {0, 0, 0, 0, 0}, true);
    if (flat.material_indices != std::vector<std::uint8_t>{10, 10, 10, 10, 0})
    {
        return false;
    }

    world.centroids[0] = {127, 0, 0};
    auto distant = checker;
    shade_material_frame(distant, world, {0, 0, 0, 0, 0}, false);
    return distant.material_indices == std::vector<std::uint8_t>{7, 7, 7, 7, 0};
}
} // namespace

namespace {
bool run_inline_brush_pose_self_test()
{
    PackedBrushAssets assets;
    assets.external_entity_slot_first = 2;
    assets.entities = {{15, 1, 17, 0}, {16, 2, 17, 17}};
    assets.sections = {
        {"ROWSTATE", {1, 0, 2, 0}, 0, 0, 2, 2},
        {"VSTATES", {0, 0, 0, 0, 0, 0, 2, 0, 2, 0, 0, 0, 0, 0, 2, 0}, 0, 0, 8, 2},
        {"VTRANS", {0, 16, 0, 1, 0, 0, 0, 3, 0, 1, 13, 0}, 0, 0, 3, 4},
        {"VTEX", {}, 0, 0, 3, 0}
    };
    const auto left = packed_brush_inline_variant_at_pose(assets, 1, 15);
    const auto right = packed_brush_inline_variant_at_pose(assets, 0, 16);
    if (left.entity != 15 || left.local_variant != 3 || right.entity != 16 || right.local_variant != 0)
        return false;
    const auto rejects = [&](std::size_t pose, std::uint16_t entity) {
        try
        {
            (void)packed_brush_inline_variant_at_pose(assets, pose, entity);
            return false;
        }
        catch (const std::runtime_error&)
        {
            return true;
        }
    };
    return rejects(2, 15) && rejects(0, 17);
}

bool run_render_mode_self_test()
{
    SourceWorld world;
    for (std::size_t index = 0; index < world.texture_palette.size(); ++index)
    {
        world.texture_palette[index] = {
            static_cast<std::uint8_t>(index),
            static_cast<std::uint8_t>(index),
            static_cast<std::uint8_t>(index),
        };
    }
    world.untextured_palette = make_untextured_palette(world.texture_palette);
    ReferenceFrame frame;
    frame.faces = {0, 0, kMissFace};
    frame.texture_indices = {1, 2, 0};
    frame.lightmap_texture_indices = {5, 6, 0};
    frame.untextured_lightmap_indices = {10, 11, 0};
    if (selected_render_indices(frame, {true, Lighting::None}) != frame.texture_indices ||
        selected_render_indices(frame, {true, Lighting::LightMap}) != frame.lightmap_texture_indices ||
        selected_render_indices(frame, {false, Lighting::LightMap}) != frame.untextured_lightmap_indices)
    {
        return false;
    }
    LiveWindowState state;
    state.mode = {false, Lighting::LightMap};
    update_live_pixels(state, frame, world);
    const auto packed_rgb = [](Rgb color) {
        return (static_cast<std::uint32_t>(color.r) << 16U) | (static_cast<std::uint32_t>(color.g) << 8U) |
               static_cast<std::uint32_t>(color.b);
    };
    if (state.pixels !=
        std::vector<std::uint32_t>{
            packed_rgb(world.untextured_palette[10]),
            packed_rgb(world.untextured_palette[11]),
            packed_rgb(world.untextured_palette[0])
        })
    {
        return false;
    }

    PackedTextureRaster packed;
    packed.indices = frame.texture_indices;
    packed.lightmapped_indices = frame.lightmap_texture_indices;
    packed.untextured_lightmap_indices = frame.untextured_lightmap_indices;
    if (selected_render_indices(packed, {true, Lighting::None}) != packed.indices ||
        selected_render_indices(packed, {true, Lighting::LightMap}) != packed.lightmapped_indices ||
        selected_render_indices(packed, {false, Lighting::LightMap}) != packed.untextured_lightmap_indices)
    {
        return false;
    }
    std::set<std::uint16_t> ramp_colors;
    int previous_red = -1;
    int previous_green = -1;
    int previous_blue = -1;
    for (int index = 0; index < kUntexturedRampColors; ++index)
    {
        const auto color = world.untextured_palette[static_cast<std::size_t>(index)];
        const int red = (color.r * 31 + 127) / 255;
        const int green = (color.g * 31 + 127) / 255;
        const int blue = (color.b * 31 + 127) / 255;
        if (red < previous_red || green < previous_green || blue < previous_blue ||
            std::max({red, green, blue}) - std::min({red, green, blue}) > 1)
        {
            return false;
        }
        previous_red = red;
        previous_green = green;
        previous_blue = blue;
        ramp_colors.insert(snes_color_word(color));
    }
    return ramp_colors.size() == kUntexturedRampColors && world.untextured_palette[64] == Rgb{} &&
           world.untextured_palette[238] == Rgb{} && world.untextured_palette[240] == world.texture_palette[240] &&
           world.untextured_palette[255] == world.texture_palette[255] &&
           world.untextured_palette[kUntexturedDiagnosticIndex] == Rgb{255, 0, 255} &&
           untextured_lightmap_index(0) == 63 && untextured_lightmap_index(63) == 0 &&
           render_mode_name({true, Lighting::None}) == "textures+None" &&
           render_mode_name({false, Lighting::LightMap}) == "untextured+LightMap" &&
           render_mode_technique({true, Lighting::None}) == 2 &&
           render_mode_technique({true, Lighting::LightMap}) == 4 &&
           render_mode_technique({false, Lighting::LightMap}) == 7 &&
           is_supported_render_mode({true, Lighting::None}) && is_supported_render_mode({true, Lighting::LightMap}) &&
           is_supported_render_mode({false, Lighting::LightMap}) &&
           !is_supported_render_mode({false, Lighting::None}) &&
           packed_render_contract({true, Lighting::None}, false) == "packed-gsu-q4-projective-block8-albedo-v1" &&
           packed_render_contract({true, Lighting::LightMap}, false) == "packed-gsu-q4-projective-block8-lightmap-v1" &&
           packed_render_contract({false, Lighting::LightMap}, true) ==
               "packed-gsu-q4-projective-block8-enabled-brush-"
               "untextured-lightmap-v1";
}
} // namespace

namespace {
bool run_exact_texture_self_test()
{
    SourceWorld world;
    world.face_count = 1;
    world.visibility_planes = {Plane{{1, 0, 0}, 10}};
    world.face_texture_infos = {0};
    world.texture_infos = {
        TextureInfo{{0, 1, 0}, 0, {0, 0, 1}, 0, 0},
    };
    world.textures = {
        MipTexture{"test", 2, 2, {10, 11, 12, 13}, true},
    };
    const auto negative = sample_exact_texture(world, 0, Ray{{0, -0.25, -1.25}, {1, 0, 0}});
    const auto positive = sample_exact_texture(world, 0, Ray{{0, 2.25, 3.75}, {1, 0, 0}});
    const auto center = sample_exact_texture(world, 0, Ray{{0, 0, 0}, {1, 0, 0}});
    const auto edge = sample_exact_texture(world, 0, Ray{{0, 0, 0}, {1, 0.75, 0}});
    const auto corner = sample_exact_texture(world, 0, Ray{{0, 0, 0}, {1, 0.75, 0.5}});

    BrushScene scene;
    scene.texture_animations.resize(1);
    BrushModelGeometry brush_model;
    BrushFace brush_face;
    brush_face.plane = world.visibility_planes[0];
    brush_face.texture_info = 0;
    brush_model.faces = {brush_face};
    const auto brush_center = sample_brush_texture(world, scene, brush_model, 0, Ray{{0, 0, 0}, {1, 0, 0}}, 0, 0.0);
    const auto brush_edge = sample_brush_texture(world, scene, brush_model, 0, Ray{{0, 0, 0}, {1, 0.75, 0}}, 0, 0.0);
    const auto brush_corner =
        sample_brush_texture(world, scene, brush_model, 0, Ray{{0, 0, 0}, {1, 0.75, 0.5}}, 0, 0.0);
    return negative.index == 11 && positive.index == 12 && std::abs(negative.distance - 0.625) < 1e-12 &&
           std::abs(positive.distance - 0.625) < 1e-12 && std::abs(center.distance - edge.distance) < 1e-12 &&
           std::abs(center.distance - corner.distance) < 1e-12 && std::abs(center.distance - 0.625) < 1e-12 &&
           std::abs(brush_center.distance - brush_edge.distance) < 1e-12 &&
           std::abs(brush_center.distance - brush_corner.distance) < 1e-12 &&
           std::abs(brush_center.distance - 0.625) < 1e-12 && snes_color_word({255, 0, 255}) == 0x7c1f;
}
} // namespace

namespace {
bool run_liquid_lighting_self_test()
{
    SourceWorld world;
    world.face_count = 2;
    world.visibility_planes = {{{1, 0, 0}, 10}, {{1, 0, 0}, 10}};
    world.face_texture_infos = {0, 1};
    world.texture_infos = {{{0, 1, 0}, 0, {0, 0, 1}, 0, 0}, {{0, 1, 0}, 0, {0, 0, 1}, 0, 1}};
    world.textures = {{"*water", 64, 64, std::vector<std::uint8_t>(4096, 17), true}, {"wall", 1, 1, {18}, true}};
    world.textures[0].turbulent = true;
    world.face_lightmaps.resize(2);
    world.texture_colormap[63][17] = 4;
    world.texture_colormap[63][18] = 5;
    ReferenceFrame frame;
    frame.faces.assign(kLogicalPixels, 0);
    frame.faces.back() = 1;
    shade_exact_texture_frame(frame, world, source_view_transform({{}, 0, 0, 0}));
    const auto lit = selected_render_indices(frame, {true, Lighting::LightMap, Lighting::LightMap});
    const auto unlit = selected_render_indices(frame, {true, Lighting::LightMap, Lighting::None});
    for (std::size_t pixel = 0; pixel < lit.size(); ++pixel)
    {
        if (frame.turbulent_pixels[pixel] != 0
                ? (lit[pixel] != 4 || unlit[pixel] != 17)
                : (lit[pixel] != 5 || unlit[pixel] != 5))
        {
            return false;
        }
    }
    {
        const RenderViewportScope viewport(RenderScale::X3);
        const auto inspection = liquid_lighting_inspection(frame, {true, Lighting::LightMap, Lighting::None});
        if (inspection["pixels"] != 85 * 74 || inspection["pixelRuns"] != Json::array({Json::array({0, 85 * 74})}))
        {
            return false;
        }
    }
    return selected_render_indices(frame, {}) == lit &&
           selected_render_indices(frame, {true, Lighting::None, Lighting::None}) == frame.texture_indices &&
           selected_render_indices(frame, {true, Lighting::None, Lighting::LightMap}) == frame.texture_indices &&
           selected_render_indices(frame, {false, Lighting::LightMap, Lighting::None}) ==
               selected_render_indices(frame, {false, Lighting::LightMap, Lighting::LightMap}) &&
           frame.lightmap_texture_indices == lit && frame.lightmap_texture_levels.front() == 63 &&
           liquid_lighting_inspection(frame, {true, Lighting::LightMap, Lighting::None})["pixels"] ==
               kLogicalPixels - 1;
}

bool run_source_turbulence_self_test()
{
    SourceWorld world;
    world.face_count = 1;
    world.colors = {{2, 0x32}};
    world.visibility_planes = {{{-1, 0, 0}, -16}};
    world.face_texture_infos = {0};
    world.face_lightmaps.resize(1);
    world.live_base_colors = {0};
    world.centroids = {{1, 0, 0}};
    world.texture_infos = {{{0, 1, 0}, -64.125, {0, 0, 1}, 128.875, 0}};
    world.textures = {{"*water", 64, 64, std::vector<std::uint8_t>(4096), true}};
    auto& texture = world.textures[0];
    texture.turbulent = true;
    for (int y = 0; y < 64; ++y)
        for (int x = 0; x < 64; ++x)
            texture.level_zero[y * 64 + x] = static_cast<std::uint8_t>(x + 3 * y);
    for (auto& row : world.texture_colormap)
        for (std::size_t i = 0; i < row.size(); ++i)
            row[i] = static_cast<std::uint8_t>(255 - i);

    auto levels = std::make_shared<MipTexture::LowerLevels>();
    texture.lower_levels = levels;
    for (unsigned level = 1; level <= 3; ++level)
    {
        const unsigned width = 64 >> level;
        auto& image = levels->at(level - 1);
        image.assign(width * width, 13);
        // The ray lands at (-64.125, 128.875). Phase zero adds (128,134)
        // in Q4, so the warped texel wraps to (7,9) before downsampling.
        image[(9 >> level) * width + (7 >> level)] = 76;
        const auto sample = sample_exact_texture(world, 0, {{}, {1, 0, 0}}, 0, level);
        if (sample.index != 13 || sample.turbulent_index != 76)
            return false;
    }

    const auto& table = source_quake_turbulence_table();
    if (table[0] != 128 || table[32] != 255 || table[64] != 128 || table[96] != 0 || table[127] != 122)
        return false;
    // Independent integer oracle, including the extra sine-period bit and Q4 floor.
    for (const int phase : {0, 1, 31, 63, 64, 96, 127})
        for (const int s : {-32768, -2049, -1025, -1, 0, 1024, 2047, 32767})
            for (const int t : {-2049, -1025, -1, 0, 1024, 2047})
            {
                const auto floor16 = [](int v) { return static_cast<int>(std::floor(v / 16.0)); };
                const auto modulo = [](int v, int period) { return (v % period + period) % period; };
                const int u = modulo(floor16(s + table[modulo(floor16(t) + phase, 128)]), 64);
                const int v = modulo(floor16(t + table[modulo(floor16(s) + phase, 128)]), 64);
                const auto expected = texture.level_zero[v * 64 + u];
                for (const double period : {0.0, 128.0 * 1000000000.0, -128.0 * 1000000000.0})
                    if (sample_source_turbulent_texture(
                            texture,
                            s / 16.0 + 0.01 + period,
                            t / 16.0 + 0.01 - period,
                            phase / 20.0
                        ) != expected)
                        return false;
            }
    if (quake_turbulence_phase(6.35) != 127 || quake_turbulence_phase(6.4) != 0 || wrapped_texel(1e30, 64) != 0 ||
        wrapped_texel(-1e30, 64) != 0)
        return false;

    world.triangles = {
        make_test_triangle({16, -64, -64}, {16, 64, -64}, {16, 64, 64}, 0, world.colors[0]),
        make_test_triangle({16, -64, -64}, {16, 64, 64}, {16, -64, 64}, 0, world.colors[0])
    };
    const Bvh bvh(world.triangles);
    const SourceCamera camera{};
    const auto view = source_view_transform(camera);
    constexpr RenderMode warped{true, Lighting::LightMap, Lighting::None, LiquidTurbulence::SnesQ4};
    const auto before = render_source_reference(world, bvh, camera, false, 6.35);
    auto after = render_source_reference(world, bvh, camera, false, 6.4);
    if (before.faces != after.faces || before.texture_indices != after.texture_indices ||
        selected_render_indices(before, warped) == selected_render_indices(after, warped) ||
        selected_render_indices(after, {true, Lighting::None, Lighting::LightMap, LiquidTurbulence::SnesQ4}) !=
            selected_render_indices(after, warped) ||
        selected_render_indices(after, {false, Lighting::LightMap, Lighting::None, LiquidTurbulence::SnesQ4}) !=
            selected_render_indices(after, {false, Lighting::LightMap}))
        return false;
    const auto lit =
        selected_render_indices(after, {true, Lighting::LightMap, Lighting::LightMap, LiquidTurbulence::SnesQ4});
    for (std::size_t pixel = 0; pixel < lit.size(); ++pixel)
        if (after.turbulent_pixels[pixel] && lit[pixel] != 255 - after.turbulent_texture_indices[pixel])
            return false;

    ExternalBspScene scene;
    auto external = std::make_unique<SourceWorld>(world);
    auto external_bvh = std::make_unique<Bvh>(external->triangles);
    scene.models.push_back(
        {1, "test.bsp", std::move(external), std::move(external_bvh), build_brush_texture_animations(world.textures)}
    );
    const std::array<ExternalBspEntityState, 1> entities{{{42, 0, 0, {-8, 0, 0}, {}}}};
    std::vector<std::uint8_t> previous;
    for (const double time : {6.35, 6.4})
    {
        FrameTextureCapture capture(world.texture_palette);
        auto composed = render_source_reference(world, bvh, camera, false, time);
        compose_source_external_bsp_models(scene, entities, 0, time, false, view, composed);
        const auto images = capture.finish();
        if (images.rows.size() != 1 || images.rows.begin()->first.catalog != 1 ||
            images.rows.begin()->second.pixels != kLogicalPixels || images.total_bytes != 4096)
            return false;
        const auto center = logical_pixel_index(64, 56);
        if (composed.entities[center] != 42 || !composed.turbulent_pixels[center] ||
            selected_render_indices(composed, warped)[center] !=
                sample_source_turbulent_texture(texture, composed.texture_s[center], composed.texture_t[center], time))
            return false;
        const auto current = selected_render_indices(composed, warped);
        if (!previous.empty() && previous == current)
            return false;
        previous = current;
    }
    // An alias that wins over water must clear liquid ownership before final selection.
    AliasAssets aliases;
    aliases.sprites = {{8, 8, -4, 4, std::vector<std::uint8_t>(64, 7)}};
    AliasRow row;
    row.dynamic_states = {{0, {1, 0, 0}}};
    row.tokens = {{false, 0}};
    aliases.rows.push_back(std::move(row));
    compose_alias_billboards(after, world, view, aliases, 0, nullptr);
    int alias_pixels = 0;
    const auto selected = selected_render_indices(after, warped);
    for (std::size_t pixel = 0; pixel < selected.size(); ++pixel)
        if (after.faces[pixel] == kAliasFace)
        {
            ++alias_pixels;
            if (after.turbulent_pixels[pixel] || selected[pixel] != 7)
                return false;
        }
    return alias_pixels > 0;
}

bool run_bsp_lightmap_self_test()
{
    SourceWorld world;
    FaceLightmap lit;
    lit.width = 2;
    lit.height = 2;
    lit.light_offset = 0;
    lit.styles = {0, 255, 255, 255};
    lit.style_count = 1;
    FaceLightmap unlit;
    auto special = unlit;
    special.missing_level = 0;
    auto multiple_styles = lit;
    multiple_styles.light_offset = 4;
    multiple_styles.styles = {32, 0, 255, 255};
    multiple_styles.style_count = 2;
    world.face_lightmaps = {lit, unlit, multiple_styles, special};
    world.lighting = {255, 0, 0, 255, 64, 64, 64, 64, 64, 64, 64, 64};
    for (std::size_t level = 0; level < world.texture_colormap.size(); ++level)
    {
        for (std::size_t index = 0; index < kQuakePaletteColors; ++index)
        {
            world.texture_colormap[level][index] = static_cast<std::uint8_t>(index);
        }
    }
    world.texture_colormap[30][17] = 42;
    world.texture_colormap[63][17] = 0;
    auto escaped = world;
    escaped.face_lightmaps[0].light_offset = 9;
    bool rejected_escape = false;
    try
    {
        static_cast<void>(sample_bsp_lightmap_level(escaped, 0, 0, 0));
    }
    catch (const std::runtime_error&)
    {
        rejected_escape = true;
    }
    return sample_bsp_lightmap_level(world, 0, 0, 0) == 0 && sample_bsp_lightmap_level(world, 0, 16, 0) == 63 &&
           sample_bsp_lightmap_level(world, 0, 8, 8) == 30 && sample_bsp_lightmap_level(world, 1, 8, 8) == 63 &&
           sample_bsp_lightmap_level(world, 2, 5, 11) == 30 && sample_bsp_lightmap_level(world, 3, 8, 8) == 0 &&
           remap_texture_index(world, 17, sample_bsp_lightmap_level(world, 1, 8, 8), 0) == 0 &&
           remap_texture_index(world, 17, sample_bsp_lightmap_level(world, 3, 8, 8), 0) == 17 &&
           remap_texture_index(world, 17, 30, 0) == 42 && remap_texture_index(world, 17, 0, 0) == 17 &&
           untextured_lightmap_index(0) == 63 && untextured_lightmap_index(30) == 33 &&
           untextured_lightmap_index(sample_bsp_lightmap_level(world, 1, 8, 8)) == 0 && rejected_escape;
}
} // namespace

namespace {
bool run_packed_brush_compact_lightmap_self_test()
{
    SourceWorld world;
    FaceLightmap lightmap;
    lightmap.width = 2;
    lightmap.height = 2;
    lightmap.light_offset = 0;
    lightmap.styles = {0, 255, 255, 255};
    lightmap.style_count = 1;
    lightmap.precombined_compact_levels = true;
    world.face_lightmaps = {lightmap};
    world.lighting = {56, 54, 56, 54};

    if (!exact_lightmap_colormap_is_identity() || sample_packed_bsp_lightmap_level(world, 0, 0, 0) != 56 ||
        sample_packed_bsp_lightmap_level(world, 0, 48, 240) != 56 ||
        sample_packed_bsp_lightmap_level(world, 0, 256, 0) != 54)
        return false;
    // Bright brush samples legitimately reach level zero. Retain both
    // endpoints and their rounded interpolation through the real sampler.
    world.lighting = {checked_packed_brush_lightmap_level(0), 63, 0, 63};
    if (sample_packed_bsp_lightmap_level(world, 0, 0, 0) != 0 ||
        sample_packed_bsp_lightmap_level(world, 0, 128, 0) != 32 ||
        sample_packed_bsp_lightmap_level(world, 0, 256, 0) != 63)
        return false;
    try
    {
        checked_packed_brush_lightmap_level(64);
    }
    catch (const std::exception&)
    {
        return true;
    }
    return false;
}
} // namespace

namespace {
bool run_packed_brush_ordering_self_test()
{
    PackedTextureRaster raster;
    raster.projected_fragments = {
        {7, 1, 4, 50, 10, 2, 100},
        {7, 2, 4, 60, 11, 2, 101},
    };
    raster.candidate_samples = {
        {7, 1, 0, 40},
        {7, 2, 0, 50},
        {7, 1, 1, 60},
        {7, 2, 1, 50},
    };
    PackedBrushGroupBounds bounds;
    bounds.records.push_back({7, 2, 8, 1, 2, 2, 2});

    const auto analysis = packed_brush_ordering_analysis(raster, bounds);
    return analysis.groups == 1 && analysis.overlap_groups == 1 && analysis.winner_cycle_groups == 1 &&
           analysis.pairwise_cycle_groups == 1 && analysis.centroid_mismatch_groups == 1 &&
           analysis.centroid_mismatch_pixels == 1;
}
} // namespace

namespace {
bool run_packed_texture_span_self_test()
{
    SourceWorld world;
    for (auto& row : world.texture_colormap)
    {
        for (std::size_t index = 0; index < kQuakePaletteColors; ++index)
        {
            row[index] = static_cast<std::uint8_t>(index);
        }
    }
    world.face_lightmaps.resize(10);
    world.face_lightmaps[9].width = 1;
    world.face_lightmaps[9].height = 1;
    world.face_lightmaps[9].light_offset = 0;
    world.face_lightmaps[9].styles = {0, 255, 255, 255};
    world.face_lightmaps[9].style_count = 1;
    world.face_lightmaps[9].precombined_compact_levels = true;
    world.lighting = {1};
    const auto make_raster = [] {
        PackedTextureRaster result;
        result.indices.resize(kLogicalPixels);
        result.lightmapped_indices.resize(kLogicalPixels);
        result.lightmap_levels.resize(kLogicalPixels);
        result.untextured_lightmap_indices.assign(kLogicalPixels, kUntexturedDiagnosticIndex);
        result.faces.resize(kLogicalPixels, kMissFace);
        result.entities.resize(kLogicalPixels);
        result.models.resize(kLogicalPixels);
        result.s_q4.resize(kLogicalPixels);
        result.t_q4.resize(kLogicalPixels);
        result.absolute_s_q4.resize(kLogicalPixels);
        result.absolute_t_q4.resize(kLogicalPixels);
        result.depth_q6.resize(kLogicalPixels);
        result.arbitration_groups.resize(kLogicalPixels, 0xffff);
        result.arbitration_depth_q6.resize(kLogicalPixels);
        result.turbulent_pixels.resize(kLogicalPixels);
        result.displayed_mips.resize(kLogicalPixels);
        return result;
    };
    auto raster = make_raster();
    MipTexture texture{"packed", 4, 2, {0, 1, 2, 3, 4, 5, 6, 7}, true};
    auto lower = std::make_shared<MipTexture::LowerLevels>();
    lower->at(0) = {21, 22};
    texture.lower_levels = std::move(lower);
    draw_packed_texture_span_projective(raster, world, texture, 9, 5, 10, 14, 1344, 1856, 0, 0, 64, 0, 64, 64);
    const auto pixel = [](int x, int y) { return logical_pixel_index(x, y); };
    const bool simple_span_passed =
        raster.indices[pixel(10, 5)] == 0 && raster.indices[pixel(11, 5)] == 1 && raster.indices[pixel(12, 5)] == 2 &&
        raster.indices[pixel(13, 5)] == 3 && raster.indices[pixel(14, 5)] == 0 &&
        raster.lightmap_levels[pixel(10, 5)] == 1 && raster.untextured_lightmap_indices[pixel(10, 5)] == 62 &&
        raster.faces[pixel(12, 5)] == 9 && raster.s_q4[pixel(13, 5)] == 48 && raster.stats.span_calls == 1 &&
        raster.spans.size() == 1 && raster.spans.front().face == 9 && raster.spans.front().first_x == 10 &&
        raster.spans.front().right_s_q4 == 64;
    if (!simple_span_passed)
    {
        return false;
    }

    auto mip = make_raster();
    world.texture_colormap[1][22] = 81;
    {
        FrameTextureCapture capture(world.texture_palette);
        mip.current_texture_id = 17;
        draw_packed_texture_span_projective(mip, world, texture, 9, 5, 10, 14, 1344, 1856, 0, 0, 64, 0, 64, 64, 1);
        const auto images = capture.finish();
        if (images.total_bytes != 2 || images.rows.at({0, 17, 1}).pixels != 5)
            return false;
    }
    if (mip.indices[pixel(11, 5)] != 21 || mip.indices[pixel(12, 5)] != 22 || mip.indices[pixel(14, 5)] != 21 ||
        mip.lightmapped_indices[pixel(13, 5)] != 81 || mip.lightmap_levels != raster.lightmap_levels ||
        mip.s_q4 != raster.s_q4 || mip.depth_q6 != raster.depth_q6 || mip.faces != raster.faces)
        return false;

    // At (0,0) phase 0 displaces both axes by 8 texels, phase 96 by zero.
    // Check an exact request and the same image serving as a streaming preview.
    MipTexture liquid{"*lava", 64, 64, std::vector<std::uint8_t>(4096, 99), true, true};
    auto liquid_mips = std::make_shared<MipTexture::LowerLevels>();
    liquid.lower_levels = liquid_mips;
    world.turbulence_table = source_quake_turbulence_table();
    for (unsigned level = 1; level <= 3; ++level)
    {
        auto& image = liquid_mips->at(level - 1);
        const unsigned width = 64 >> level;
        image.assign(width * width, 42);
        image[(8 >> level) * (width + 1)] = 81;
        FrameTextureCache cache;
        {
            FrameTextureCapture seed(world.texture_palette);
            seed.record(0, 0, liquid, level);
            cache.update(seed.finish(), 4096, 0, false);
        }
        for (const auto phase : {0, 96})
        {
            auto liquid_frame = make_raster();
            liquid_frame.turbulence_phase = static_cast<std::uint8_t>(phase);
            const auto draw = [&](unsigned request) {
                draw_packed_texture_span_projective(
                    liquid_frame, world, liquid, 9, 5, 10, 10, 1344, 1344, 0, 0, 0, 0, 64, 64, request
                );
                const auto p = pixel(10, 5);
                const auto expected = phase == 0 ? 81 : 42;
                return liquid_frame.indices[p] == expected && liquid_frame.lightmapped_indices[p] == expected &&
                       liquid_frame.displayed_mips[p] == static_cast<int>(level);
            };
            if (!draw(level))
                return false;
            FrameTextureCapture preview(world.texture_palette, &cache);
            ExactTextureSample sample{99, 0, 0, 0, true, 99, 0};
            if (!draw(0) || preview.source(0, liquid, 0, sample, phase / 20.0) != static_cast<int>(level) ||
                sample.index != 42 || sample.turbulent_index != liquid_frame.indices[pixel(10, 5)])
                return false;
            const auto captured = preview.finish();
            if (captured.rows.at({0, 0, level}).preview_pixels != 2)
                return false;
        }
    }

    MipTexture split_texture{"split", 32, 1, std::vector<std::uint8_t>(32), true};
    for (std::size_t index = 0; index < split_texture.level_zero.size(); ++index)
    {
        split_texture.level_zero[index] = static_cast<std::uint8_t>(index);
    }
    auto affine = make_raster();
    auto projective = make_raster();
    draw_packed_texture_span_affine(affine, world, split_texture, 9, 6, 0, 16, 64, 2112, 0, 0, 256, 0, 64, 128);
    draw_packed_texture_span_projective(projective, world, split_texture, 9, 6, 0, 16, 64, 2112, 0, 0, 256, 0, 64, 128);
    auto degenerate = make_raster();
    draw_packed_texture_span_projective(degenerate, world, split_texture, 9, 7, 3, 3, 448, 448, 16, 0, 128, 0, 64, 128);
    return affine.absolute_s_q4[pixel(8, 6)] == 128 && projective.absolute_s_q4[pixel(8, 6)] == 85 &&
           affine.indices[pixel(8, 6)] == 8 && projective.indices[pixel(8, 6)] == 5 &&
           projective.depth_q6[pixel(8, 6)] > 64 && projective.depth_q6[pixel(8, 6)] < 128 &&
           degenerate.absolute_s_q4[pixel(3, 7)] == 16 && degenerate.depth_q6[pixel(3, 7)] == 64;
}
} // namespace

namespace {
bool run_texture_mapping_fidelity_self_test()
{
    SourceWorld world;
    world.textures.push_back({"fidelity", 8, 4, std::vector<std::uint8_t>(32), true});
    world.texture_infos.resize(1);
    world.face_texture_infos.resize(10);

    ReferenceFrame source;
    source.faces.resize(kLogicalPixels, kMissFace);
    source.texture_indices.resize(kLogicalPixels);
    source.texture_s.resize(kLogicalPixels);
    source.texture_t.resize(kLogicalPixels);
    PackedTextureRaster packed;
    packed.faces.resize(kLogicalPixels, kMissFace);
    packed.indices.resize(kLogicalPixels);
    packed.absolute_s_q4.resize(kLogicalPixels);
    packed.absolute_t_q4.resize(kLogicalPixels);
    const auto empty = compare_texture_mapping_fidelity(world, source, packed);
    const auto empty_json = Json::parse(texture_mapping_fidelity_json(&empty, "test").dump());
    if (empty.owner_match_pixels != kLogicalPixels || empty.comparable_pixels != 0 ||
        empty_json.at("available") != false || empty_json.at("comparablePixels") != 0 ||
        empty_json.at("unavailableReason") != "no-same-owner-geometry-pixels" ||
        !texture_mapping_fidelity_json(nullptr, "test").is_null())
    {
        return false;
    }
    for (const auto* key :
         {"exactTexelRatio",
          "withinOneTexelRatio",
          "withinTwoTexelsRatio",
          "withinFourTexelsRatio",
          "meanSErrorQ4",
          "meanTErrorQ4",
          "maxSErrorQ4",
          "maxTErrorQ4",
          "firstBeyondTwoTexels",
          "firstBeyondFourTexels"})
    {
        if (!empty_json.at(key).is_null())
        {
            return false;
        }
    }
    std::ranges::fill(source.faces, 9);
    const auto disjoint = compare_texture_mapping_fidelity(world, source, packed);
    if (disjoint.comparable_pixels != 0 || disjoint.owner_mismatch_pixels != kLogicalPixels ||
        texture_mapping_fidelity_json(&disjoint, "test").at("available") != false)
    {
        return false;
    }
    std::ranges::fill(source.faces, kMissFace);
    const auto rejected = [&](const ReferenceFrame& source_frame, const PackedTextureRaster& packed_frame) {
        try
        {
            static_cast<void>(compare_texture_mapping_fidelity(world, source_frame, packed_frame));
            return false;
        }
        catch (const std::runtime_error&)
        {
            return true;
        }
    };
    auto malformed_source = source;
    malformed_source.texture_s.pop_back();
    if (!rejected(malformed_source, packed))
    {
        return false;
    }
    malformed_source = source;
    auto malformed_packed = packed;
    malformed_source.faces[0] = malformed_packed.faces[0] = 99;
    if (!rejected(malformed_source, malformed_packed))
    {
        return false;
    }
    malformed_source.faces[0] = malformed_packed.faces[0] = 9;
    malformed_source.texture_s[0] = std::numeric_limits<double>::quiet_NaN();
    if (!rejected(malformed_source, malformed_packed))
    {
        return false;
    }
    const auto pixel = [](int x) { return logical_pixel_index(x, 5); };
    for (int x = 10; x <= 12; ++x)
    {
        source.faces[pixel(x)] = 9;
        packed.faces[pixel(x)] = 9;
    }
    source.texture_s[pixel(10)] = 0.0;
    source.texture_s[pixel(11)] = 1.0;
    source.texture_s[pixel(12)] = 2.0;
    packed.absolute_s_q4[pixel(10)] = 0;
    packed.absolute_s_q4[pixel(11)] = 31;
    packed.absolute_s_q4[pixel(12)] = 65;
    source.texture_indices[pixel(10)] = 1;
    source.texture_indices[pixel(11)] = 2;
    source.texture_indices[pixel(12)] = 3;
    packed.indices[pixel(10)] = 1;
    packed.indices[pixel(11)] = 2;
    packed.indices[pixel(12)] = 4;
    source.faces[pixel(13)] = 9;

    const auto fidelity = compare_texture_mapping_fidelity(world, source, packed);
    const auto fidelity_json = texture_mapping_fidelity_json(&fidelity, "test");
    return fidelity_json.at("available") == true && fidelity_json.at("unavailableReason").is_null() &&
           fidelity_json.at("withinFourTexelsRatio") == 1.0 && fidelity_json.at("meanSErrorQ4") == 16.0 &&
           fidelity_json.at("maxSErrorQ4") == 33 && fidelity.owner_match_pixels == kLogicalPixels - 1 &&
           fidelity.owner_mismatch_pixels == 1 && fidelity.comparable_pixels == 3 && fidelity.exact_texel_pixels == 2 &&
           fidelity.within_one_texel_pixels == 2 && fidelity.within_two_texel_pixels == 2 &&
           fidelity.within_four_texel_pixels == 3 && fidelity.max_s_error_q4 == 33 && fidelity.max_t_error_q4 == 0 &&
           fidelity.first_beyond_two_texels == static_cast<int>(pixel(12)) && fidelity.first_beyond_four_texels == -1 &&
           fidelity.first_face == 9 && fidelity.first_source_s_q4 == 32 && fidelity.first_packed_s_q4 == 65 &&
           fidelity.first_source_index == 3 && fidelity.first_packed_index == 4;
}
} // namespace

namespace {
bool run_quantized_world_self_test()
{
    SourceWorld world;
    world.face_count = 1;
    world.visibility_planes.resize(1);
    world.packed_visibility_planes = {{64, 0, 0, 0}};
    if (!face_is_visible(world, {-1, 0, 0, 0, 0}, {}, 0) || face_is_visible(world, {1, 0, 0, 0, 0}, {}, 0))
    {
        return false;
    }
    world.plane_cull_guard_mask = {1};
    if (!face_is_visible(world, {1, 0, 0, 0, 0}, {}, 0))
    {
        return false;
    }
    world.plane_cull_guard_mask.clear();
    // The runtime subtracts in signed 16 bits. This case is negative only
    // after the positive mathematical result wraps through 0xffff.
    world.packed_visibility_planes = {{64, 64, 64, -32768}};
    if (!face_is_visible(world, {127, 127, 127, 0, 0}, {}, 0))
    {
        return false;
    }

    const FaceColor color{3, 0x43};
    const std::array<Vec3, 4> collapsed = {Vec3{0, 0, 0}, Vec3{0, 0, 0}, Vec3{1, 0, 0}, Vec3{0, 0, 0}};
    append_face_triangles(world, collapsed, 0, color);
    if (!world.triangles.empty())
    {
        return false;
    }
    const std::array<Vec3, 4> drawable = {Vec3{0, 0, 0}, Vec3{1, 0, 0}, Vec3{1, 1, 0}, Vec3{0, 1, 0}};
    append_face_triangles(world, drawable, 0, color);
    return world.triangles.size() == 2;
}
} // namespace

namespace {
bool run_frustum_geometry_rounding_self_test()
{
    // A shallow side-frustum edge must retain its small negative correction.
    if (interpolate_view_nearest_q12(71, 60, 251) != 70)
        return false;
    for (int delta = -32768; delta <= 32767; ++delta)
        for (const int factor : {0, 1, 251, 1024, 2047, 2048})
            for (const int base : {-30000, -1, 0, 1, 30000})
            {
                const int other = wrap_i16(base + delta);
                const int rounded = static_cast<int>(std::floor(static_cast<double>(delta) * factor / 4096.0 + 0.5));
                if (interpolate_view_nearest_q12(base, other, factor) != wrap_i16(base + rounded))
                    return false;
            }
    return true;
}

bool run_current_pipeline_self_test()
{
    SourceWorld world;
    world.face_count = 1;
    world.live_material_palette = kPalette;
    world.live_base_colors = {0};
    world.centroids = {{8, 0, 0}};
    world.packed_vertices = {
        {8, -2, -2},
        {8, 2, -2},
        {8, 0, 2},
    };
    world.face_vertex_ids = {{0, 1, 2}};
    world.reciprocal_table.resize(1024);
    for (std::size_t depth_q4 = 4; depth_q4 < world.reciprocal_table.size(); ++depth_q4)
    {
        world.reciprocal_table[depth_q4] =
            static_cast<std::uint16_t>(std::lround(24576.0 / static_cast<double>(depth_q4)));
    }
    PacketSelection packet;
    packet.source_faces = {0};
    const Camera camera{};
    const auto center = project_packed_vertex(world, {8, 0, 0}, camera);
    const auto raster = render_current_pipeline(world, packet, camera, false, 0, false);
    const auto center_pixel = logical_pixel_index(64, 56);
    return center.state == 1 && center.screen.x == 64 && center.screen.y == 56 &&
           raster.frame.faces[center_pixel] == 0 && raster.stats.fan_triangles == 1 && raster.stats.plot_writes > 0;
}
} // namespace

namespace {
bool run_span_endpoint_self_test()
{
    RasterResult raster;
    raster.frame.faces.resize(kLogicalPixels, kMissFace);
    raster_span_band(raster, 10, 12, 20, 20, 40, 48, 7, 0, true);
    const auto owner = [&](int x, int y) { return raster.frame.faces[logical_pixel_index(x, y)]; };
    return owner(20, 10) == 7 && owner(40, 10) == 7 && owner(48, 12) == 7 && owner(49, 12) == kMissFace &&
           raster.stats.span_calls == 7;
}
} // namespace

namespace {
bool run_demo_timing_self_test()
{
    const std::vector<std::uint16_t> ticks{0, 3, 3, 5};
    return demo_pose_at_tick(ticks, 0) == 0 && demo_pose_at_tick(ticks, 2) == 0 && demo_pose_at_tick(ticks, 3) == 2 &&
           demo_pose_at_tick(ticks, 5) == 3;
}
} // namespace

namespace {
bool run_precise_demo_self_test()
{
    const auto view = source_view_transform({{1.0, 2.0, 3.0}, 0.0, 0.0, 0.0});
    const auto close = [](double left, double right) { return std::abs(left - right) < 1e-12; };
    const auto half_advanced = 10.0 + playback_source_delta(1.0, PlaybackSpeed::Half);
    const auto step_indices = step_demo_pose_indices(2226, 30);
    std::size_t ordered_pose = 0;
    const auto ordered_first = advance_ordered_demo_pose(step_indices.size(), ordered_pose);
    const auto ordered_second = advance_ordered_demo_pose(step_indices.size(), ordered_pose);
    ordered_pose = step_indices.size() - 1U;
    const auto ordered_wrap = advance_ordered_demo_pose(step_indices.size(), ordered_pose);
    advance_ordered_demo_pose(2226, ordered_pose, 10);
    const bool stride_advanced = ordered_pose == 10;
    ordered_pose = 2220;
    const auto stride_wrap = advance_ordered_demo_pose(2226, ordered_pose, 10);
    double early_deadline = 0.499;
    const bool early_advance = consume_ordered_demo_deadline(0.5, true, early_deadline);
    double exact_deadline = 0.5;
    const bool exact_advance = consume_ordered_demo_deadline(0.5, true, exact_deadline);
    double unpresented_deadline = 0.75;
    const bool unpresented_advance = consume_ordered_demo_deadline(0.5, false, unpresented_deadline);
    return constant_step_pose_at_time(4, 0.0, 30.0) == 0 && constant_step_pose_at_time(4, 0.032, 30.0) == 0 &&
           constant_step_pose_at_time(4, 0.034, 30.0) == 1 && constant_step_pose_at_time(4, 0.067, 30.0) == 2 &&
           constant_step_pose_at_time(4, 10.0, 30.0) == 3 && constant_step_pose_at_time(4, 0.333, 3.0) == 0 &&
           constant_step_pose_at_time(4, 0.334, 3.0) == 1 && close(constant_step_duration(2226, 30.0), 74.2) &&
           close(playback_speed_scale(PlaybackSpeed::Realtime), 1.0) &&
           close(playback_speed_scale(PlaybackSpeed::Half), 0.5) &&
           close(playback_speed_scale(PlaybackSpeed::Quarter), 0.25) &&
           close(10.0 + playback_source_delta(1.0, PlaybackSpeed::Realtime), 11.0) && close(half_advanced, 10.5) &&
           close(half_advanced + playback_source_delta(1.0, PlaybackSpeed::Quarter), 10.75) &&
           close(constant_step_duration(2226, 30.0) / playback_speed_scale(PlaybackSpeed::Half), 148.4) &&
           close(constant_step_duration(2226, 30.0) / playback_speed_scale(PlaybackSpeed::Quarter), 296.8) &&
           close(constant_step_duration(step_indices.size(), 3.0), 223.0 / 3.0) && step_indices.size() == 223 &&
           step_indices[1] == 10 && step_indices.back() == 2220 && ordered_first.advanced && !ordered_first.wrapped &&
           ordered_second.advanced && !ordered_second.wrapped && ordered_wrap.advanced && ordered_wrap.wrapped &&
           ordered_pose == 0 && stride_advanced && stride_wrap.advanced && stride_wrap.wrapped && ordered_pose == 0 &&
           !early_advance && close(early_deadline, 0.499) && exact_advance && close(exact_deadline, 0.0) &&
           !unpresented_advance && close(unpresented_deadline, 0.75) && close(view.origin.x, 1.0) &&
           close(view.origin.y, 2.0) && close(view.origin.z, 3.0) && close(view.forward.x, 1.0) &&
           close(view.forward.y, 0.0) && close(view.forward.z, 0.0) && close(view.screen_right.x, 0.0) &&
           close(view.screen_right.y, -1.0) && close(view.screen_right.z, 0.0) && close(view.up.x, 0.0) &&
           close(view.up.y, 0.0) && close(view.up.z, 1.0);
}
} // namespace

namespace {
bool run_packed_alias_occlusion_self_test()
{
    AliasAssets assets;
    assets.sprites = {
        {16, 16, -8, 8, std::vector<std::uint8_t>(std::size_t{16} * 16U, 4)},
        {16, 16, -8, 8, std::vector<std::uint8_t>(std::size_t{16} * 16U, 5)},
    };
    AliasRow row;
    row.dynamic_states = {
        {0, {16, 0, 0}},
        {1, {8, 0, 0}},
    };
    row.tokens = {{false, 0}, {false, 1}};
    assets.rows.push_back(std::move(row));
    std::vector<std::uint8_t> opaque(kLogicalPixels, 3);
    std::vector<std::int16_t> depth(kLogicalPixels, std::numeric_limits<std::int16_t>::max());
    const auto occluded = logical_pixel_index(64, 56);
    const auto visible = occluded + 1;
    depth[occluded] = 128;
    depth[visible] = 129;
    AliasCoverage coverage;
    AliasVisibilityRow visibility_row;
    std::vector<std::int16_t> composed_depth;
    const auto composed = compose_post_opaque_alias_indices(
        opaque,
        depth,
        Camera{},
        assets,
        0,
        RenderMode{true, Lighting::LightMap},
        &coverage,
        &visibility_row,
        &composed_depth
    );
    return composed_depth[occluded] == 128 && composed_depth[visible] == 128 &&
           composed[occluded] == opaque[occluded] && composed[visible] == 5 && coverage.packed_plot_pixels > 0 &&
           coverage.packed_visible_pixels > 0 && coverage.packed_opaque_occluded_pixels > 0 &&
           visibility_row.tokens.size() == 2 &&
           std::ranges::any_of(visibility_row.tokens[0].candidates, [](std::uint8_t value) { return value == 0; }) &&
           std::ranges::any_of(visibility_row.tokens[0].candidates, [](std::uint8_t value) { return value == 1; }) &&
           coverage.packed_visible_pixels + coverage.packed_opaque_occluded_pixels == coverage.packed_plot_pixels;
}
} // namespace

namespace {
bool run_alias_inspection_self_test()
{
    AliasAssets assets;
    assets.sprites = {
        {8, 8, -4, 4, std::vector<std::uint8_t>(std::size_t{8} * 8U, 4)},
        {8, 8, -4, 4, std::vector<std::uint8_t>(std::size_t{8} * 8U, 5)},
    };
    AliasRow row;
    row.dynamic_states = {{0, {8, 0, 0}}, {1, {16, 0, 0}}};
    row.tokens = {{false, 0, 7, 9}, {false, 1, 11, 13}};
    assets.rows.push_back(std::move(row));
    std::vector<std::uint8_t> opaque(kLogicalPixels, 3);
    std::vector<std::int16_t> depth(kLogicalPixels, std::numeric_limits<std::int16_t>::max());
    AliasCoverage coverage;
    const auto composed = compose_post_opaque_alias_indices(
        opaque,
        depth,
        Camera{},
        assets,
        0,
        RenderMode{true, Lighting::LightMap},
        &coverage
    );
    const auto inspection = packed_alias_inspection(Camera{}, assets, 0, coverage);
    return inspection.at("available").get<bool>() && composed.at(56 * kLogicalWidth + 64) == 4 &&
           inspection.at("aliases").size() == 2 &&
           inspection.at("orderingContract") == "global-depth-q6-far-to-near-stable-token-ties" &&
           inspection.at("aliases").at(0).at("paintOrdinal") == 0 &&
           inspection.at("aliases").at(0).at("tokenOrdinal") == 1 &&
           inspection.at("aliases").at(0).at("group").at("leaf") == 11 &&
           inspection.at("aliases").at(1).at("paintOrdinal") == 1 &&
           inspection.at("aliases").at(1).at("tokenOrdinal") == 0 &&
           inspection.at("aliases").at(1).at("group").at("parent") == 9 &&
           inspection.at("aliases").at(0).at("pixels").at("overwrittenByAlias") == 144 &&
           inspection.at("aliases").at(0).at("pixels").at("finalOwned") == 0 &&
           inspection.at("aliases").at(1).at("pixels").at("overwroteAlias") == 144 &&
           inspection.at("aliases").at(1).at("pixels").at("finalOwned") == 576 &&
           inspection.at("summary").at("aliasOverwritePairs") == 1 &&
           inspection.at("summary").at("fartherOverNearerPixels") == 0 &&
           inspection.at("overwrites").at(0).at("earlierToken") == 1 &&
           inspection.at("overwrites").at(0).at("laterToken") == 0 &&
           inspection.at("overwrites").at(0).at("pixels") == 144 &&
           inspection.at("overwrites").at(0).at("fartherOverNearer") == false;
}
} // namespace

namespace {
bool run_alias_order_self_test()
{
    AliasAssets assets;
    AliasRow row;
    row.dynamic_states = {{0, {8, 0, 0}}, {0, {16, 0, 0}}, {0, {16, 0, 0}}};
    row.tokens = {{false, 0, 7, 9}, {false, 1, 11, 13}, {false, 2, 5, 3}};
    assets.rows.push_back(std::move(row));
    const auto views = ordered_packed_alias_views(Camera{}, assets, 0);
    return views.size() == 3 && views[0].token == 1 && views[1].token == 2 && views[2].token == 0 &&
           views[0].depth_q6 == views[1].depth_q6 && views[1].depth_q6 > views[2].depth_q6;
}
} // namespace

namespace {
bool run_alias_visibility_encoding_self_test()
{
    OrderedPackedReplay replay;
    replay.source_pose_count = 11;
    replay.source_rate = 30;
    replay.step_rate = 30;
    replay.stride = 1;
    for (std::uint16_t pose = 0; pose < replay.source_pose_count; ++pose)
    {
        replay.frames.push_back({pose, {}, {}});
    }
    AliasAssets aliases;
    aliases.camera_fingerprint = 0x1122334455667788ULL;
    aliases.package_fingerprint = 0x8877665544332211ULL;
    aliases.rows.resize(replay.source_pose_count);
    aliases.rows[0].tokens = {{false, 0}, {false, 1}};
    aliases.rows[10].tokens = {{false, 0}};
    std::vector<AliasVisibilityRow> rows(replay.source_pose_count);
    rows[0].tokens = {{{1, 1}}, {{1, 0, 1}}};
    rows[10].tokens = {{{0, 0}}};
    const auto encoded = encode_ordered_alias_visibility(replay, aliases, rows, true);
    const auto directory = read_u32(encoded, 28);
    const auto dictionary = directory + replay.source_pose_count * 2U;
    const auto first = read_u16(encoded, dictionary);
    const auto last = read_u16(encoded, dictionary + 2U);
    return encoded.size() == kAliasVisibilityHalfbankBytes &&
           std::equal(encoded.begin(), encoded.begin() + 4, "QAV2") &&
           read_u16(encoded, 4) == kAliasVisibilityVersion && read_u16(encoded, 8) == 11 &&
           read_u16(encoded, 10) == 11 && read_u16(encoded, 12) == 1 && read_u16(encoded, 16) == 30 &&
           read_u16(encoded, 20) == 1 && read_u16(encoded, 26) == 2 && read_u16(encoded, directory) == 0x11 &&
           read_u16(encoded, directory + 2U) == 0 && read_u16(encoded, directory + 10U * 2U) == 0x21 &&
           encoded[first] == 1 && encoded[first + 1] == kAliasVisibilityPartial && read_u16(encoded, first + 2) == 3 &&
           encoded[first + 4] == 5 && encoded[last] == 0 && encoded[last + 1] == kAliasVisibilityHidden &&
           read_u16(encoded, last + 2) == 2 && alias_read_u64(encoded, 40) == aliases.camera_fingerprint &&
           alias_read_u64(encoded, 48) == aliases.package_fingerprint;
}
} // namespace

bool run_self_test()
{
    // The ROM rounds the odd X3 width upward: both raster projection and
    // source rays must use (43,37), even though integer width/2 is 42.
    bool viewport_contract = true;
    for (const auto scale : {RenderScale::X2, RenderScale::X3})
    {
        const RenderViewportScope viewport(scale);
        const bool x2 = scale == RenderScale::X2;
        const int center_x = x2 ? 64 : 43, center_y = x2 ? 56 : 37, focal = x2 ? 96 : 64;
        const auto view = source_view_transform(SourceCamera{});
        const auto ray = view_ray(view, center_x, center_y);
        {
            const RenderViewportScope play(scale, 64, ViewportLayout::Playable);
            const auto play_ray = view_ray(view, center_x, 0);
            const RenderViewportScope panel(scale, 64, ViewportLayout::Intermission);
            const auto panel_ray = view_ray(view, center_x, x2 ? 6 : 4);
            viewport_contract &= render_center_y() == center_y && render_focal_length() == focal &&
                std::abs(dot(play_ray.direction, view.up) - dot(panel_ray.direction, view.up)) < 1e-12;
            const auto next = view_ray(view, center_x, render_height());
            const RenderViewportScope lower(scale, 64, ViewportLayout::IntermissionTail);
            const auto first = view_ray(view, center_x, render_height() - (x2 ? 16 : 8));
            viewport_contract &= std::abs(dot(next.direction, view.up) - dot(first.direction, view.up)) < 1e-12;
        }
        viewport_contract &=
            render_center_x() == center_x && render_center_y() == center_y && render_focal_length() == focal &&
            std::abs(dot(ray.direction, view.screen_right) - 0.5 / focal) < 1e-12 &&
            std::abs(dot(ray.direction, view.up) + 0.5 / focal) < 1e-12;
    }
    viewport_contract &= [&] {
        for (int focal = 33; focal <= 64; ++focal)
        {
            const RenderViewportScope viewport(RenderScale::X3, focal);
            for (int q = -4096; q <= 4096; ++q)
                if (render_project_q7(q) != static_cast<int>(std::floor(q * focal / 64.0)) * 4)
                    return false;
            if (render_wide_frustum() != (focal < 43))
                return false;
            const auto edge = project_packed_alias_axis(1, -1, 2048, 37 * 128, true, 74);
            if (edge.first_q7 != 37 * 128 - 4 || edge.last_q7 != 37 * 128 + (focal == 64 ? 4 : 0))
                return false;
            {
                const RenderViewportScope target(RenderScale::X3);
                if (render_focal_length() != 64)
                    return false;
            }
            if (render_focal_length() != focal)
                return false;
        }
        return true;
    }();
    const bool ordered_rates =
        supported_ordered_replay_step_rate(3) && supported_ordered_replay_step_rate(30) &&
        !supported_ordered_replay_step_rate(1) && !supported_ordered_replay_step_rate(10) &&
        std::abs(constant_step_duration(223, 3.0) - 223.0 / 3.0) < 1e-9 &&
        std::abs(constant_step_duration(2226, 30.0) - 74.2) < 1e-9 &&
        constant_step_pose_at_time(2226, 74.18, 30.0) == 2225;
    bool passed = true;
    const auto check = [&](bool result, const char* name) {
        if (!result)
        {
            std::cerr << "self-test failed: " << name << '\n';
            passed = false;
        }
    };
    check(viewport_contract, "native_viewport_projection_contract");
    check(run_brush_reference_self_test(), "run_brush_reference_self_test");
    check(run_quake_audio_self_test(), "run_quake_audio_self_test");
    check(run_gameplay_self_test(), "run_gameplay_self_test");
    check(run_inline_brush_pose_self_test(), "run_inline_brush_pose_self_test");
    check(run_particle_self_test(), "run_particle_self_test");
    check(run_particle_option_contract_self_test(), "run_particle_option_contract_self_test");
    check(run_raw_owner_plane_self_test(), "run_raw_owner_plane_self_test");
    check(run_raw_owner_option_self_test(), "run_raw_owner_option_self_test");
    check(run_projection_ray_owner_option_self_test(), "run_projection_ray_owner_option_self_test");
    check(run_external_bsp_replay_self_test(), "run_external_bsp_replay_self_test");
    check(run_surface_visibility_self_test(), "run_surface_visibility_self_test");
    check(
        table_index(-1) == 255 && kSinTable[1] == 2 && kCosTable[1] == 64 && kSinTable[255] == -2 &&
            kSinTable[64] == 64 && kSinTable[192] == -64,
        "native_camera_angle_table"
    );
    check(run_bvh_tie_self_test(), "run_bvh_tie_self_test");
    check(run_painter_rank_self_test(), "run_painter_rank_self_test");
    check(run_packet_selection_self_test(), "run_packet_selection_self_test");
    check(run_material_layer_self_test(), "run_material_layer_self_test");
    check(run_render_mode_self_test(), "run_render_mode_self_test");
    check(run_exact_texture_self_test(), "run_exact_texture_self_test");
    check(run_liquid_lighting_self_test(), "run_liquid_lighting_self_test");
    check(run_source_turbulence_self_test(), "run_source_turbulence_self_test");
    check(run_bsp_lightmap_self_test(), "run_bsp_lightmap_self_test");
    check(run_packed_brush_compact_lightmap_self_test(), "run_packed_brush_compact_lightmap_self_test");
    check(run_packed_brush_coordinate_self_test(), "run_packed_brush_coordinate_self_test");
    check(run_packed_brush_ordering_self_test(), "run_packed_brush_ordering_self_test");
    check(run_packed_texture_span_self_test(), "run_packed_texture_span_self_test");
    check(run_texture_mapping_fidelity_self_test(), "run_texture_mapping_fidelity_self_test");
    check(run_packed_material_chunk_self_test(), "run_packed_material_chunk_self_test");
    check(run_quantized_world_self_test(), "run_quantized_world_self_test");
    check(run_frustum_geometry_rounding_self_test(), "run_frustum_geometry_rounding_self_test");
    check(run_current_pipeline_self_test(), "run_current_pipeline_self_test");
    check(run_span_endpoint_self_test(), "run_span_endpoint_self_test");
    check(run_demo_timing_self_test(), "run_demo_timing_self_test");
    check(run_precise_demo_self_test(), "run_precise_demo_self_test");
    check(run_packed_alias_occlusion_self_test(), "run_packed_alias_occlusion_self_test");
    check(run_alias_storage_loader_self_test(), "run_alias_storage_loader_self_test");
    check(run_packed_alias_projection_self_test(), "run_packed_alias_projection_self_test");
    check(run_alias_order_self_test(), "run_alias_order_self_test");
    check(run_alias_inspection_self_test(), "run_alias_inspection_self_test");
    check(run_quake_sky_self_test(), "run_quake_sky_self_test");
    check(run_alias_visibility_encoding_self_test(), "run_alias_visibility_encoding_self_test");
    check(ordered_rates, "ordered_rates");
    return passed;
}

} // namespace quake_bsp_reference
