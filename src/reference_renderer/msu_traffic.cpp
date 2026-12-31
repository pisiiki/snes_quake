#include "msu_traffic.hpp"
#include "aliases.hpp"
#include "gameplay.hpp"
#include "textured_live.hpp"

namespace quake_bsp_reference {

void MsuLayout::load(const Json& billboards, const SourceWorld& world, std::string_view map)
{
    if (billboards.contains("msuTraffic"))
    {
        const auto& layout = billboards.at("msuTraffic");
        layout.at("visibilityBytes").get_to(visibility);
        layout.at("coordinateKeys").get_to(coordinates);
        layout.at("lightmapBytes").get_to(lightmaps);
        layout.at("spriteRomBytes").get_to(sprite_rom);
        sprite_offsets = layout.value("spriteRomOffsets", std::vector<unsigned>{});
        if (!std::ranges::is_sorted(sprite_offsets))
            fail("resident sprite offsets are not sorted");
        layout.at("effectBytes").get_to(effects);
        layout.at("contactPlanes").get_to(contact_planes);
        if (coordinates.size() != static_cast<std::size_t>(world.face_count) ||
            lightmaps.size() != coordinates.size() || visibility.empty() ||
            std::ranges::any_of(contact_planes, [](const auto& p) { return p[0] < 0 || p[0] >= 3; }))
            fail("gameplay MSU layout disagrees with packed world");
        linked = true;
        return;
    }
    // Older exports restored the canonical data and discarded ROM residency.
    // Report a conservative world estimate rather than assuming zero traffic.
    for (int face = 0; face < world.face_count; ++face)
    {
        coordinates.push_back(static_cast<unsigned>(face + 1));
        const auto& grid = world.face_lightmaps.at(face);
        lightmaps.push_back(map != "e1m1" && grid.light_offset >= 0 ? grid.width * grid.height : 0);
    }
    sprite_rom.push_back(map == "e1m1" ? 29780 : map == "e1m2" ? 20750 : map == "e1m4" ? 5180 : 32768);
    if (map == "e1m1")
        effects = {1539, 2592, 2907, 1017, 1593, 1719, 1998, 1332, 972, 720, 1566, 1566, 1323,
                   495, 1260, 2331, 1773, 2682, 1377};
}

void MsuTraffic::request(MsuChannel channel, std::size_t key, unsigned bytes, unsigned reads)
{
    if (!bytes || cached(channel, key, bytes, false))
        return;
    const auto index = static_cast<unsigned>(channel);
    auto& queue = queues_[index];
    for (auto& read : queue)
        if (read.key == key && read.bytes == bytes)
        {
            // A newer scene still needs this read. Retain its FIFO position
            // and any partial delivery, without charging for it a second time.
            read.last_draw = draw_;
            return;
        }
    queue.push_back({key, bytes, bytes, draw_});
    auto& counter = frame.channels[index];
    counter.requested += bytes;
    counter.pending += bytes;
    counter.reads += reads;
}

void MsuTraffic::finish_draw()
{
    // Compare the entire sampled scene, including frames with no sprites.
    // Effects instead stay relevant until another cue replaces their slot.
    for (std::size_t i = 0; i < queues_.size(); ++i)
    {
        const bool effects = i == static_cast<unsigned>(MsuChannel::Effects);
        if (!effects && !frame.sampled)
            continue;
        auto& counter = frame.channels[i];
        std::erase_if(queues_[i], [&](const Read& read) {
            if (effects ? std::ranges::find(sound_slots_, read.key) != sound_slots_.end() : read.last_draw == draw_)
                return false;
            counter.pending -= read.remaining;
            counter.dropped += read.remaining;
            return true;
        });
    }
}

std::uint64_t MsuFrame::pending() const
{
    std::uint64_t total = 0;
    for (const auto& channel : channels)
        total += channel.pending;
    return total;
}

std::uint64_t MsuFrame::dropped() const
{
    std::uint64_t total = 0;
    for (const auto& channel : channels)
        total += channel.dropped;
    return total;
}

Json MsuFrame::inspection(std::uint64_t bsp) const
{
    constexpr std::array names{"visibility", "coordinates", "lightmaps", "sprites", "effects"};
    Json by_type = Json::object();
    for (std::size_t i = 0; i < channels.size(); ++i)
    {
        const auto& c = channels[i];
        by_type[names[i]] = {{"requestedBytes", c.requested}, {"reads", c.reads}, {"pendingBytes", c.pending},
                             {"droppedBytes", c.dropped}, {"transferredBytes", c.transferred},
                             {"kibPerSecond", rate(c.transferred)}};
    }
    return {{"layout", linked ? "cartridge" : "estimated"}, {"frameSeconds", seconds}, {"romDraw", sampled},
            {"budgetBytes", budget}, {"nativeBytes", budget - available}, {"pendingBytes", pending()},
            {"droppedBytes", dropped()}, {"bspReservedBytes", reserved}, {"bspReturnedBytes", returned},
            {"bspBudgetBytes", available}, {"bspBudgetKiBPerSecond", rate(available)},
            {"bspBytes", bsp}, {"bspKiBPerSecond", rate(bsp)}, {"channels", std::move(by_type)}};
}

void MsuTraffic::serve(std::uint64_t allowance)
{
    for (std::size_t i = 0; i < queues_.size() && allowance; ++i)
    {
        auto& queue = queues_[i];
        auto& counter = frame.channels[i];
        while (!queue.empty() && allowance)
        {
            auto& read = queue.front();
            const auto sent = static_cast<unsigned>(std::min<std::uint64_t>(read.remaining, allowance));
            allowance -= sent;
            frame.available -= sent;
            counter.transferred += sent;
            counter.pending -= sent;
            read.remaining -= sent;
            if (!read.remaining)
            {
                // A cancelled or partial transfer cannot warm the cache.
                cached(static_cast<MsuChannel>(i), read.key, read.bytes, true);
                queue.pop_front();
            }
        }
    }
}

double MsuTraffic::advance(double seconds, int kib_per_second, int draws_per_second, unsigned reserve_percent)
{
    // Divide the same integer payload budget between both users. Carry
    // hundredths of a byte so even a 1% floor works on a 1 KiB/s link.
    const double rate = kib_per_second * 1024.0;
    frame.seconds = seconds;
    const auto exact = fraction_ + seconds * rate;
    frame.available = frame.budget = static_cast<std::uint64_t>(exact);
    fraction_ = exact - static_cast<double>(frame.budget);
    for (auto& channel : frame.channels)
    {
        channel.reads = 0;
        channel.requested = channel.transferred = channel.dropped = 0;
    }
    const auto share = frame.budget * reserve_percent + reserve_fraction_;
    frame.reserved = share / 100;
    frame.returned = 0;
    reserve_fraction_ = static_cast<unsigned>(share % 100);
    serve(frame.budget - frame.reserved);
    // Sample the most recent pose, at most once per desktop frame. Never
    // replay missed draws after a pause or invent intermediate camera poses.
    draw_phase_ += seconds * draws_per_second;
    frame.sampled = !draw_ || (seconds > 0 && (!draws_per_second || draw_phase_ >= 1));
    draw_phase_ -= std::floor(draw_phase_);
    return rate ? static_cast<double>(frame.available) / rate : 0;
}

void MsuTraffic::return_unused(double seconds, int kib_per_second, std::uint64_t bsp_delivered)
{
    if (!frame.reserved || seconds <= 0 || frame.available <= bsp_delivered)
        return;
    const auto before = frame.available;
    const auto unused = static_cast<std::uint64_t>(seconds * kib_per_second * 1024.0 + 1e-9);
    serve(std::min(unused, before - bsp_delivered));
    frame.returned = before - frame.available;
}

bool MsuTraffic::Fifo::hit(std::size_t key, unsigned bytes, unsigned limit, unsigned slots, unsigned max_item,
                           bool insert)
{
    if (bytes > max_item || bytes > limit)
        return false;
    const auto entry = std::pair{key, bytes};
    if (std::ranges::find(rows, entry) != rows.end())
        return true;
    if (!insert)
        return false;
    while (used + bytes > limit || rows.size() >= slots)
    {
        used -= rows.front().second;
        rows.pop_front();
    }
    rows.push_back(entry);
    used += bytes;
    return false;
}

bool MsuTraffic::coordinate_hit(unsigned key, unsigned bytes, bool insert)
{
    if (bytes > 32)
        return false;
    const auto tag = (key << 6) | bytes;
    if (map_ == "e1m2")
    {
        const auto set = (key ^ (key >> 8)) & 15;
        for (unsigned way = 0; way < 4; ++way)
            if (uv_tags_[4 * set + way] == tag)
                return true;
        if (insert)
            uv_tags_[4 * set + (uv_next_[set]++ & 3)] = tag;
        return false;
    }
    const unsigned shift = map_ == "start" || map_ == "e1m4" ? 9 : 8;
    auto& slot = uv_tags_[(key ^ (key >> shift)) & ((1U << shift) - 1)];
    return insert ? std::exchange(slot, tag) == tag : slot == tag;
}

bool MsuTraffic::cached(MsuChannel channel, std::size_t key, unsigned bytes, bool insert)
{
    if (channel == MsuChannel::Visibility)
    {
        if (insert)
            leaf_ = key;
        return leaf_ == key;
    }
    if (channel == MsuChannel::Coordinates)
        return coordinate_hit(static_cast<unsigned>(key), bytes, insert);
    if (channel == MsuChannel::Lightmaps)
    {
        const unsigned capacity = map_ == "start" ? 0x71F0 : map_ == "e1m2" ? 0x2FFA :
                                  map_ == "e1m3" ? 0x7B00 : 0x1480;
        const unsigned overhead = map_ == "start" || map_ == "e1m2" ? 4 : 2;
        return lightmaps_.hit(key, bytes + overhead, capacity, 65536, capacity, insert);
    }
    if (channel == MsuChannel::Sprites)
    {
        if (map_ == "e1m1")
            return sprites_.hit(key, bytes, 27 * 768, 27, 768, insert) ||
                   (flat_ && bytes > 768 && large_sprites_.hit(key, bytes, 5 * 1536, 5, 1536, insert));
        if (map_ == "e1m2")
            return sprites_.hit(key, bytes, flat_ ? 0x5BFA : 0x2C00, 48, 1856, insert);
        if (map_ == "start")
            return sprites_.hit(key, bytes, 0x7080, 48, 0x7080, insert);
    }
    return false;
}

bool MsuLayout::contact(const GameplayRenderSnapshot& snapshot) const
{
    const auto position = snapshot.native_camera.position_q2();
    return std::ranges::any_of(contact_planes, [&](const auto& p) { return position[p[0]] == p[1]; });
}

void MsuTraffic::world(const MsuLayout& layout, const GameplayRenderSnapshot& snapshot,
                       const SourceWorld& world, const PackedTextureRaster& raster, std::size_t leaf,
                       std::span<const std::uint8_t> visibility)
{
    map_ = snapshot.map;
    frame.linked = layout.linked;
    const bool flat = snapshot.technique == 3;
    if (flat != flat_)
    {
        frame.sampled = true;
        flat_ = flat;
        sprites_ = {};
        large_sprites_ = {};
        lightmaps_ = {};
        uv_tags_ = {};
        uv_next_ = {};
    }
    if (!frame.sampled)
        return;
    ++draw_;
    if (layout.contact(snapshot))
        leaf += layout.visibility.size() / 2;
    request(MsuChannel::Visibility, leaf, layout.linked ? layout.visibility.at(leaf) :
            static_cast<unsigned>(4 + (layout.coordinates.size() + 7) / 8));
    if (flat)
        return;

    // Spans retain painter order and include occluded work. Inline brush
    // materials are appended after the packed world face directory.
    std::vector<bool> seen(layout.coordinates.size());
    for (const auto& span : raster.spans)
    {
        const auto face = span.face;
        if (face >= seen.size() || seen[face])
            continue;
        seen[face] = true;
        if (!visibility.empty() && !(visibility[face / 8] & (1U << (face % 8))))
            continue;
        const auto key = layout.coordinates[face];
        const auto bytes = static_cast<unsigned>(world.face_texture_coordinates.at(face).size() * 4);
        if (key)
            request(MsuChannel::Coordinates, key, bytes);
        const auto grid = layout.lightmaps[face];
        if (snapshot.technique != 2)
            request(MsuChannel::Lightmaps, face, grid);
    }
}

void MsuTraffic::sprite(const MsuLayout& layout, const AliasSprite& sprite)
{
    if (!frame.sampled)
        return;
    const auto offset = sprite.pixel_offset;
    const auto bank = offset / 32768;
    if ((bank < layout.sprite_rom.size() && offset % 32768 < layout.sprite_rom[bank]) ||
        std::ranges::binary_search(layout.sprite_offsets, offset))
        return;
    request(MsuChannel::Sprites, offset, static_cast<unsigned>(sprite.pixels.size()));
}

void MsuTraffic::effect(const MsuLayout& layout, std::string_view name)
{
    // Order matches IndustrialForeground and IndustrialAuxCues. Ambient
    // tracks and already resident effects do not consume the data port.
    static constexpr std::array names{
        "weapons/lock4.wav", "soldier/sight1.wav", "soldier/sattck1.wav", "soldier/pain1.wav",
        "soldier/pain2.wav", "soldier/death1.wav", "soldier/idle.wav", "weapons/ax1.wav", "player/axhit2.wav",
        "misc/talk.wav", "player/plyrjmp8.wav", "misc/water1.wav", "misc/water2.wav", "player/land.wav",
        "player/land2.wav", "player/h2ojump.wav", "player/gasp1.wav", "player/gasp2.wav", "items/r_item1.wav"};
    const auto index = static_cast<unsigned>(std::ranges::find(names, name) - names.begin());
    if (index >= names.size() || index >= layout.effects.size())
        return;
    const auto size = layout.effects[index];
    if (std::ranges::find(sound_slots_, index + 1) != sound_slots_.end())
        return;
    auto slot = sound_slots_.begin();
    if (index >= 16)
        slot += index == 18 ? 3 : 2;
    else if (index < 10)
    {
        const bool voice2 = sound_slots_[0] > 10 && sound_slots_[0] <= 16;
        slot = std::min_element(slot + (voice2 ? 1 : 0), sound_slots_.end(), [&](auto a, auto b) {
            return (a ? layout.effects[a - 1] : 0) < (b ? layout.effects[b - 1] : 0);
        });
    }
    *slot = index + 1;
    request(MsuChannel::Effects, index + 1, size, index < 16 ? (size + 191) / 192 : 1);
}

void test_msu_traffic()
{
    MsuTraffic traffic;
    auto& frame = traffic.frame;
    traffic.request(MsuChannel::Visibility, 10, 100);
    traffic.request(MsuChannel::Coordinates, 20, 200);
    if (traffic.advance(0.25, 1) != 0 || frame.budget != 256 || frame.pending() != 44 ||
        frame.channels[0].transferred != 100 || frame.channels[1].transferred != 156)
        fail("shared MSU budget failed to defer gameplay traffic");
    if (traffic.advance(0, 1) != 0 || traffic.advance(1, 0) != 0 || frame.pending() != 44 ||
        traffic.advance(0.25, 1) != 212.0 / 1024 || frame.pending() || frame.available != 212)
        fail("paused or stalled MSU link lost payload");
    if (traffic.advance(0.5 / 1024, 1) != 0 || traffic.advance(0.5 / 1024, 1) != 1.0 / 1024)
        fail("shared MSU failed to carry fractional bytes");

    SourceWorld world;
    world.face_texture_coordinates.resize(2);
    world.face_texture_coordinates[0].resize(4);
    MsuLayout layout;
    layout.linked = true;
    layout.visibility = {16, 8};
    layout.coordinates = {1, 2};
    layout.lightmaps = {12, 32};
    layout.sprite_rom = {20};
    layout.sprite_offsets = {32768 + 16};
    layout.effects = {200};
    PackedTextureRaster raster;
    raster.spans.resize(3);
    raster.spans[2].face = 1;
    GameplayRenderSnapshot snapshot;
    snapshot.map = "e1m2";
    AliasSprite sprite;
    sprite.pixels.resize(128);
    auto render = [&](unsigned leaf) {
        traffic.advance(1, 1);
        const std::array<std::uint8_t, 1> visible{1};
        traffic.world(layout, snapshot, world, raster, leaf, visible);
        sprite.pixel_offset = 0;
        traffic.sprite(layout, sprite);
        sprite.pixel_offset = 32768 + 16;
        traffic.sprite(layout, sprite);
        sprite.pixel_offset = 20;
        traffic.sprite(layout, sprite);
        traffic.effect(layout, "weapons/lock4.wav");
        traffic.finish_draw();
    };
    render(0);
    if (frame.pending() != 16 + 16 + 12 + 128 + 200 || frame.channels[4].reads != 2)
        fail("cold MSU traffic counted resident data or duplicate spans");
    render(0);
    if (frame.pending() || frame.available != 1024 - (16 + 16 + 12 + 128 + 200))
        fail("warm MSU cache reloaded the stationary view");
    render(1);
    if (frame.pending() != 8 || frame.channels[0].requested != 8)
        fail("MSU visibility did not follow the leaf change");
    traffic.advance(0.125, 1, 4);
    if (frame.sampled)
        fail("desktop presentation triggered an extra simulated ROM draw");
    traffic.effect(layout, "weapons/lock4.wav");
    traffic.advance(0.125, 1, 4);
    if (!frame.sampled)
        fail("simulated ROM draw cadence lost elapsed time");

    // Sample one view repeatedly, then look away mid-sprite. Only the
    // unsent remainder is obsolete. Revisiting must fetch it from scratch.
    traffic = {};
    const auto scene = [&](unsigned leaf, bool visible, bool show_sprite) {
        const std::array<std::uint8_t, 1> mask{static_cast<std::uint8_t>(visible)};
        traffic.world(layout, snapshot, world, raster, leaf, mask);
        if (show_sprite)
        {
            traffic.sprite(layout, sprite);
            traffic.sprite(layout, sprite);
        }
        traffic.finish_draw();
    };
    traffic.advance(0, 1);
    scene(0, true, true);
    if (frame.pending() != 172 || frame.channels[3].reads != 1)
        fail("repeated sprite reference multiplied the pending read");
    traffic.advance(64.0 / 1024, 1, 4);
    scene(1, false, false);
    if (frame.sampled || frame.pending() != 108 || frame.dropped())
        fail("unsampled desktop frame discarded live traffic");
    traffic.advance(8.0 / 1024, 1);
    scene(0, true, true);
    if (frame.pending() != 100 || frame.channels[3].requested || frame.dropped())
        fail("partially transferred sprite restarted on a repeated draw");
    traffic.advance(0.125, 0);
    scene(1, false, false);
    if (frame.dropped() != 100 || frame.channels[3].dropped != 100 || frame.pending() != 8)
        fail("obsolete sprite survived a scene change or refunded transmitted bytes");
    traffic.advance(0.125, 0);
    scene(0, true, true);
    if (frame.dropped() != 8 || frame.pending() != 128 || frame.channels[3].requested != 128)
        fail("cancelled read warmed the cache or displaced a completed visibility row");
    traffic.advance(0.125, 1);
    scene(0, true, true);
    if (frame.pending() || frame.channels[3].transferred != 128)
        fail("completed sprite was not cached");

    traffic = {};
    traffic.advance(0, 0);
    scene(0, true, false);
    traffic.advance(1, 0);
    scene(1, false, false);
    if (frame.dropped() != 44 || frame.pending() != 8)
        fail("obsolete leaf, UV and lightmap reads were not retired");
    traffic.advance(1, 0);
    scene(0, true, false);
    if (frame.pending() != 44 || frame.dropped() != 8)
        fail("unserved world data was treated as resident");

    layout.effects.resize(16, 200);
    traffic.effect(layout, "player/plyrjmp8.wav");
    traffic.finish_draw();
    traffic.advance(0.01, 0, 5);
    traffic.finish_draw();
    if (frame.channels[4].pending != 200 || frame.dropped())
        fail("pending cue expired without replacement");
    traffic.effect(layout, "player/land.wav");
    traffic.finish_draw();
    if (frame.channels[4].pending != 200 || frame.channels[4].dropped != 200)
        fail("replaced effect continued to consume bandwidth");

    traffic = {};
    traffic.request(MsuChannel::Sprites, 1, 4096);
    unsigned bsp = 0;
    for (unsigned i = 0; i < 100; ++i)
    {
        traffic.advance(1.0 / 1024, 1, 5, 1);
        bsp += static_cast<unsigned>(frame.available);
    }
    if (bsp != 1 || frame.pending() != 4096 - 99)
        fail("low-rate BSP reservation rounded down forever");
    if (traffic.advance(0.25, 1, 5, 25) != 64.0 / 1024 || frame.reserved != 64 || frame.available != 64)
        fail("gameplay starved the reserved BSP share");
    if (traffic.advance(0.25, 1, 5, 100) != 0.25 || frame.channels[3].transferred)
        fail("full BSP reservation leaked bandwidth to gameplay");
    traffic.return_unused(248.0 / 1024, 1, 4); // 4 bytes of setup time, 4 bytes of data.
    if (frame.available != 8 || frame.returned != 248 || frame.channels[3].transferred != 248)
        fail("returning spare BSP time double-counted setup or data");
    if (traffic.advance(0.25, 1, 5, 0) != 0 || frame.reserved || frame.channels[3].transferred != 256)
        fail("idle BSP link held back gameplay traffic");
}

} // namespace quake_bsp_reference
