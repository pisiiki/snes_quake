#include "mip_demand.hpp"
#include "viewport.hpp"

namespace quake_bsp_reference {
namespace {

using Histogram = std::array<unsigned, 4>;

struct Demand
{
    Histogram quake{};
    Histogram isotropic{};
    Histogram minor{};
    unsigned unknown{};
};

struct Gradient
{
    double s;
    double t;
};

unsigned level(double texels)
{
    return texels >= 8 ? 3 : texels >= 4 ? 2 : texels >= 2 ? 1 : 0;
}

void observe(Demand& demand, Gradient dx, Gradient dy)
{
    // Typical isotropic lookup uses the longer screen-axis derivative.
    // The smaller singular value guards against blurring an oblique surface
    // whose other axis still needs fine detail.
    const double longest = std::max(std::hypot(dx.s, dx.t), std::hypot(dy.s, dy.t));
    const double a = std::hypot(dx.s + dy.t, dx.t - dy.s);
    const double b = std::hypot(dx.s - dy.t, dx.t + dy.s);
    ++demand.isotropic[level(longest)];
    ++demand.minor[level(std::abs(a - b) * 0.5)];
}

std::optional<Gradient> gradient(const PackedTextureRaster& frame, std::size_t p, std::size_t stride,
                                 int position, int extent)
{
    const auto same = [&](std::size_t q) {
        return frame.entities[q] == 0 && frame.faces[q] == frame.faces[p];
    };
    const auto lo = position > 0 && same(p - stride) ? p - stride : p;
    const auto hi = position + 1 < extent && same(p + stride) ? p + stride : p;
    if (lo == hi)
        return std::nullopt;
    // Unwrapped Q4 samples prevent a repeating texture seam from looking far away.
    const double scale = lo != p && hi != p ? 32.0 : 16.0;
    return Gradient{(frame.absolute_s_q4[hi] - frame.absolute_s_q4[lo]) / scale,
                    (frame.absolute_t_q4[hi] - frame.absolute_t_q4[lo]) / scale};
}

Json counts(const Demand& d)
{
    return {{"quake", d.quake}, {"isotropic", d.isotropic}, {"minor", d.minor}, {"unknown", d.unknown}};
}

unsigned face_level(double z, double axis_length, int focal)
{
    // WinQuake's default scale thresholds and texinfo adjustment, expressed
    // in source map units. Equality chooses the finer level.
    const int adjust = axis_length < 0.32 ? 4 : axis_length < 0.49 ? 3 : axis_length < 0.99 ? 2 : 1;
    const double base = focal * adjust;
    return z <= base ? 0 : z <= 2.5 * base ? 1 : z <= 5 * base ? 2 : 3;
}

unsigned face_level(double depth, const TextureInfo& axes)
{
    const double scale = (std::sqrt(length_squared(axes.s_axis)) + std::sqrt(length_squared(axes.t_axis))) / 2;
    return face_level(depth, scale, render_focal_length());
}

Json collect(const PackedTextureRaster& frame, const SourceWorld& world, const auto& choose)
{
    std::vector<int> levels(world.face_texture_ids.size(), -1);
    std::map<unsigned, Demand> materials;
    std::array<Demand, 4> depths{};
    for (int y = 0; y < render_height(); ++y)
        for (int x = 0; x < render_width(); ++x)
        {
            const auto p = logical_pixel_index(x, y);
            const auto face = frame.faces[p];
            if (face == kMissFace || frame.entities[p] || (face < world.face_sky_mask.size() && world.face_sky_mask[face]))
                continue;
            const auto id = world.face_texture_ids.at(face);
            if (id == 255 || world.packed_textures.at(id).turbulent)
                continue;
            const auto dx = gradient(frame, p, 1, x, render_width());
            const auto dy = gradient(frame, p, kLogicalWidth, y, render_height());
            const double z = frame.depth_q6[p] * kWorldScale / 64;
            auto& depth = depths[z < 128 ? 0 : z < 256 ? 1 : z < 512 ? 2 : 3];
            auto& material = materials[id];
            auto& mip = levels[face];
            if (mip < 0)
                mip = static_cast<int>(choose(face));
            ++material.quake[mip];
            ++depth.quake[mip];
            if (!dx || !dy)
            {
                ++depth.unknown;
                ++material.unknown;
                continue;
            }
            observe(material, *dx, *dy);
            observe(depth, *dx, *dy);
        }
    auto rows = Json::array();
    for (const auto& [id, demand] : materials)
    {
        const auto& texture = world.packed_textures.at(id);
        auto row = counts(demand);
        row["id"] = id;
        row["level0Bytes"] = texture.width * texture.height;
        rows.push_back(std::move(row));
    }
    auto bands = Json::array();
    for (const auto& depth : depths)
        bands.push_back(counts(depth));
    return {{"textures", std::move(rows)}, {"depthBands", std::move(bands)}};
}

} // namespace

unsigned packed_mip_level(std::span<const TexturedViewVertex> clipped, const TextureInfo& axes)
{
    const auto nearest = std::ranges::min_element(clipped, {}, [](const auto& point) { return point.view.depth_q6; });
    if (nearest == clipped.end())
        fail("cannot select a mip level for an empty polygon");
    return face_level(nearest->view.depth_q6 * kWorldScale / 64, axes);
}

std::vector<unsigned> source_mip_levels(const ReferenceFrame& frame, const SourceWorld& world)
{
    // The source ray tracer has no clipped polygon. Use its nearest world
    // hit for the entire face, before brushes or actors cover any pixels.
    std::vector<double> nearest(world.face_texture_infos.size(), std::numeric_limits<double>::infinity());
    for (std::size_t p = 0; p < frame.faces.size(); ++p)
        if (const auto face = frame.faces[p]; face != kMissFace)
            nearest.at(face) = std::min(nearest.at(face), frame.depths.at(p));
    std::vector<unsigned> levels(nearest.size());
    for (std::size_t face = 0; face < nearest.size(); ++face)
    {
        if (!std::isfinite(nearest[face]))
            continue;
        const auto& axes = world.texture_infos.at(world.face_texture_infos[face]);
        levels[face] = face_level(nearest[face], axes);
    }
    return levels;
}

Json inspect_mip_demand(const PackedTextureRaster& frame, const SourceWorld& world, const Camera& camera)
{
    return collect(frame, world, [&](std::uint16_t face) {
        // Use the nearest clipped vertex even if that part of the face is
        // hidden. A single level serves the whole face, including thin edges.
        std::vector<TexturedViewVertex> polygon;
        for (const auto index : world.face_vertex_ids.at(face))
            polygon.push_back({transform_packed_vertex(world, world.packed_vertices.at(index), camera), 0, 0});
        const auto clipped = clip_textured_frustum(polygon);
        if (clipped.size() < 3)
            fail("visible mip face clipped away");
        return packed_mip_level(clipped, world.texture_infos.at(world.face_texture_infos.at(face)));
    });
}

namespace {
void test_authored_mipmaps()
{
    // One 8x8 texture with a gap after level zero. The lower colors cannot
    // be obtained by filtering the uniform base image.
    std::vector<std::uint8_t> lump(8 + 129);
    lump[0] = 1;
    lump[4] = 8;
    auto texture = std::span(lump).subspan(8);
    texture[16] = texture[20] = 8;
    texture[24] = 40;
    texture[28] = 108;
    texture[32] = 124;
    texture[36] = 128;
    std::ranges::fill(texture.subspan(40, 64), 7);
    texture[123] = 31;
    texture[127] = 42;
    texture[128] = 53;
    SourceWorld world;
    world.textures = parse_mip_textures(lump);
    world.visibility_planes = {{{1, 0, 0}, 512}};
    world.texture_infos = {{{0, 1, 0}, 0, {0, 0, 1}, 0, 0}};
    world.face_texture_infos = {0};
    world.face_lightmaps.resize(1);
    world.texture_colormap[63][53] = 71;
    const Ray ray{{0, -0.5, 15.75}, {1, 0, 0}};
    const std::array expected{7, 31, 42, 53};
    for (unsigned level = 0; level < expected.size(); ++level)
        if (sample_exact_texture(world, 0, ray, 0, level).index != expected[level])
            fail("authored mip offset or wrapping mismatch");

    const RenderViewportScope viewport(RenderScale::X2);
    ReferenceFrame frame;
    frame.faces.assign(kLogicalPixels, kMissFace);
    frame.faces[0] = frame.faces[1] = 0;
    frame.depths = {512, 640};
    const auto view = source_view_transform({{}, 0, 0, 0});
    shade_exact_texture_frame(frame, world, view, 0, true);
    if (frame.texture_indices[0] != 53 || frame.lightmap_texture_indices[1] != 71)
        fail("source mip sample did not retain BSP lighting");
    shade_exact_texture_frame(frame, world, view);
    if (frame.texture_indices[0] != 7)
        fail("disabling mipmaps did not restore the original texture");
    world.face_sky_mask = {1};
    if (source_mip_levels(frame, world).at(0) != 3)
        fail("sky ignored the selected mip");
    world.face_sky_mask[0] = 0;
    world.textures[0].turbulent = true;
    if (source_mip_levels(frame, world).at(0) != 3)
        fail("turbulent surface ignored the selected mip");
    world.textures[0].turbulent = false;
    frame.depths[1] = 80;
    if (source_mip_levels(frame, world).at(0) != 0)
        fail("source mip selection ignored the nearest hit");
    const std::array<TexturedViewVertex, 3> polygon{{{{0, 0, 1921}}, {{0, 0, 961}}, {{0, 0, 1920}}}};
    if (packed_mip_level(polygon, world.texture_infos[0]) != 2)
        fail("packed mip selection ignored the nearest clipped vertex");
    texture[36] = 0;
    if (parse_mip_textures(lump).at(0).sample(7, 7, 3) != 7)
        fail("missing mip did not fall back to level zero");
    texture[36] = 129;
    try
    {
        parse_mip_textures(lump);
    }
    catch (const std::runtime_error&)
    {
        return;
    }
    fail("truncated authored mip level was accepted");
}
} // namespace

void test_mip_demand()
{
    test_authored_mipmaps();
    if (face_level(96, 1, 96) != 0 || face_level(96.25, 1, 96) != 1 ||
        face_level(240, 1, 96) != 1 || face_level(240.25, 1, 96) != 2 ||
        face_level(480, 1, 96) != 2 || face_level(480.25, 1, 96) != 3 ||
        face_level(128, 0.5, 64) != 0 || face_level(128, 1, 64) != 1)
        fail("mip face thresholds or texture axis adjustment mismatch");
    Demand demand;
    for (double size : {1.9375, 2.0, 4.0, 8.0})
        observe(demand, {size, 0}, {0, -size});
    observe(demand, {8, 0}, {0, 1});
    observe(demand, {4, 0}, {4, 0});
    if (demand.isotropic != Histogram{1, 1, 2, 2} || demand.minor != Histogram{3, 1, 1, 1})
        fail("mip footprint thresholds or anisotropy mismatch");

    const RenderViewportScope viewport(RenderScale::X3, 64, ViewportLayout::Playable);
    SourceWorld world;
    world.face_texture_ids = {0, 0};
    world.packed_textures.resize(1);
    PackedTextureRaster frame;
    frame.faces.assign(kLogicalPixels, kMissFace);
    frame.entities.resize(kLogicalPixels);
    frame.depth_q6.assign(kLogicalPixels, 1024);
    frame.absolute_s_q4.resize(kLogicalPixels);
    frame.absolute_t_q4.resize(kLogicalPixels);
    for (int y = 0; y < 2; ++y)
        for (int x = 0; x < 3; ++x)
        {
            const auto p = logical_pixel_index(x, y);
            frame.faces[p] = x == 2 ? 1 : 0;
            frame.absolute_s_q4[p] = static_cast<std::int16_t>(x * 64);
            frame.absolute_t_q4[p] = static_cast<std::int16_t>(y * 64);
        }
    frame.faces[logical_pixel_index(render_width(), 0)] = 0; // Stride padding.
    const auto report = collect(frame, world, [](unsigned face) { return face == 0 ? 2 : 0; });
    const auto& rows = report.at("textures");
    if (rows.size() != 1 || rows.at(0).at("unknown") != 2 || rows.at(0).at("minor").at(2) != 4 ||
        rows.at(0).at("quake") != Json::array({2, 0, 4, 0}) ||
        report.at("depthBands").at(2).at("isotropic").at(2) != 4)
        fail("mip observer crossed face or viewport boundaries");
}

} // namespace quake_bsp_reference
