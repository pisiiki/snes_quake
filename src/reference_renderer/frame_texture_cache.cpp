#include "frame_textures.hpp"

namespace quake_bsp_reference {

unsigned FrameTextureRow::next_mip(unsigned current) const
{
    if (levels)
        for (auto level = current + 1; level <= 3; ++level)
            if (!levels->at(level - 1).empty())
                return level;
    return current;
}

void FrameTextureCache::trim(std::uint64_t limit, const FrameTextureKey* incoming)
{
    // Work in quality bands, LRU within a band. A freshly reduced M0
    // competes with the other M1s in the next pass. Only the last pass
    // can discard an image with no coarser level. No unbounded retries.
    for (unsigned band = 0; band <= 3 && used_bytes > limit; ++band)
    {
        std::vector<FrameTextureKey> candidates;
        for (const auto& [key, row] : rows)
        {
            if (!row.resident() || (incoming && row.target))
                continue;
            const bool last = row.next_mip(key.mip) == key.mip;
            if ((last ? 3U : key.mip) == band && !(incoming && row.bytes() <= row.keep_bytes))
                candidates.push_back(key);
        }
        std::ranges::sort(candidates, {}, [&](const auto& key) {
            const auto& row = rows.at(key);
            return std::pair{row.preview_pixels != 0, row.last_use};
        });
        for (auto key : candidates)
        {
            auto& row = rows.at(key);
            const auto age = std::exchange(row.last_use, 0);
            used_bytes -= row.bytes();
            --resident_count;
            const auto next = row.next_mip(key.mip);
            if (next != key.mip)
            {
                FrameTextureRow smaller;
                smaller.name = row.name;
                smaller.width = row.width >> (next - key.mip);
                smaller.height = row.height >> (next - key.mip);
                smaller.levels = row.levels;
                smaller.palette = row.palette;
                smaller.make_preview(row.levels->at(next - 1));
                key.mip = next;
                const auto [it, inserted] = rows.try_emplace(key, std::move(smaller));
                auto& coarse = it->second;
                // Never promote a stale raster if a catalog slot was rebound.
                if (inserted || (coarse.name == smaller.name && coarse.width == smaller.width &&
                                 coarse.height == smaller.height && coarse.preview == smaller.preview))
                {
                    if (!coarse.resident())
                    {
                        used_bytes += coarse.bytes();
                        ++resident_count;
                    }
                    coarse.last_use = std::max(coarse.last_use, age);
                    coarse.keep_bytes = std::max(coarse.keep_bytes, row.keep_bytes);
                    ++(incoming ? transfer.downgrades : stats.downgrades);
                    if (incoming && !transfer_needed(*incoming))
                        return;
                }
                else
                    ++(incoming ? transfer.evictions : stats.evictions);
            }
            else
                ++(incoming ? transfer.evictions : stats.evictions);
            if (used_bytes <= limit)
                return;
        }
    }
    if (used_bytes > limit)
        fail("texture cache cannot reserve the selected image");
}

void FrameTextureCache::update(FrameTextureList frame, std::uint64_t capacity, double now, bool streaming)
{
    // Re-admitting the same oversized working set on every frame would
    // alternate exact hits and reductions even with a stationary camera.
    bool settled = !streaming && instant_capacity_ == capacity && frame.total_bytes == frame_bytes;
    texture_count = frame.texture_count;
    frame_bytes = frame.total_bytes;
    for (auto& [key, row] : frame.rows)
    {
        row.first_seen = now;
        const auto previous = rows.find(key);
        if (previous == rows.end())
        {
            settled = false;
            continue;
        }
        auto& old = previous->second;
        // A catalog slot may be rebound. Reuse an upload and its cache
        // identity only while it describes the same indexed image.
        if (row.name == old.name && row.width == old.width && row.height == old.height && row.preview == old.preview)
        {
            settled &= old.pixels == row.pixels && old.levels == row.levels;
            if (old.pixels)
                row.first_seen = old.first_seen;
            row.image = std::move(old.image);
            row.last_use = old.last_use;
        }
        else
        {
            settled = false;
            if (streaming && transfer.reserved && key == transfer.queue.front())
            {
                transfer.reserved = 0;
                transfer.payload_bytes = transfer.setup_seconds = 0;
            }
        }
    }

    // Keep previously resident images that are not in this frame. Incoming
    // keys take precedence, even when their contents have changed.
    for (auto& [key, row] : rows)
        row.pixels = row.coverage = row.preview_pixels = 0;
    frame.rows.merge(rows);
    rows = std::move(frame.rows);
    simulate(capacity, streaming, settled);
}

void FrameTextureCache::replay_cold(std::uint64_t capacity)
{
    for (auto& [key, row] : rows)
        row.last_use = 0;
    sequence_ = 0;
    simulate(capacity);
}

void FrameTextureCache::simulate(std::uint64_t capacity, bool streaming, bool settled)
{
    // The visibility inventory gives a set, not a raster access trace.
    // Serve all hits from the frame-start cache before admitting misses.
    // Map order breaks ties deterministically within each group.
    stats = {};
    instant_capacity_ = streaming ? std::nullopt : std::optional{capacity};
    for (auto& [key, row] : rows)
    {
        row.hit = row.pixels && row.resident();
        if (row.hit)
            ++stats.hits;
        if (row.hit || (row.preview_pixels && row.resident()))
            row.last_use = ++sequence_;
    }

    used_bytes = 0;
    resident_count = 0;
    for (auto& [key, row] : rows)
    {
        if (row.pixels && !row.hit)
        {
            ++stats.misses;
            stats.requested_bytes += row.bytes();
            if (row.bytes() > capacity)
            {
                ++stats.bypasses;
                continue;
            }
            if (!streaming && !settled)
                row.last_use = ++sequence_;
        }
        if (row.resident())
        {
            ++resident_count;
            used_bytes += row.bytes();
        }
    }
    trim(capacity);
    if (streaming)
        schedule(capacity);
    std::erase_if(rows, [](const auto& entry) {
        const auto& row = entry.second;
        return !row.pixels && !row.queued && !row.resident();
    });
}

namespace {
void test_mip_pressure()
{
    MipTexture texture{"wall", 8, 8, std::vector<std::uint8_t>(64, 10), true};
    auto levels = std::make_shared<MipTexture::LowerLevels>();
    std::array<Rgb, 256> palette{};
    for (unsigned mip = 1; mip <= 3; ++mip)
    {
        levels->at(mip - 1).assign(64U >> (2 * mip), static_cast<std::uint8_t>(10 + mip));
        palette.at(10 + mip).r = static_cast<std::uint8_t>(mip);
    }
    texture.lower_levels = levels;
    FrameTextureCache cache;
    FrameTextureCapture frame(palette);
    frame.record(0, 7, texture, 0);
    frame.record(1, 7, texture, 0, 1);
    cache.update(frame.finish(), 128, 0);
    // Alternate between catalogs at each mip, retaining the original age
    // even when a replacement is created after both sources left the view.
    unsigned capacity = 128;
    for (unsigned mip = 1; mip <= 4; ++mip)
        for (unsigned catalog = 0; catalog < 2; ++catalog)
        {
            const auto before = 64U >> (2 * (mip - 1));
            const auto after = 64U >> (2 * mip);
            capacity -= before - after;
            cache.update({}, capacity, 0);
            if (cache.stats.requested_bytes || cache.used_bytes != capacity ||
                cache.stats.downgrades != (mip < 4) || cache.stats.evictions != (mip == 4) ||
                cache.resident_count != (mip == 4 ? 1 - catalog : 2))
                fail("balanced cache reduction broke storage, LRU or demand accounting");
            if (mip < 4)
            {
                const auto& row = cache.rows.at({catalog, 7, mip});
                if (!row.resident() || row.pixels || row.preview.size() != after ||
                    row.preview.front() != IM_COL32(mip, 0, 0, 255))
                    fail("inactive cache reduction lost the original authored mip");
            }
        }

    for (unsigned repeat = 0; repeat < 3; ++repeat)
    {
        FrameTextureCapture stationary(palette);
        stationary.record(0, 7, texture, 0);
        stationary.record(1, 8, texture, 0);
        cache.update(stationary.finish(), 80, 0);
        if (!cache.rows.at({0, 7, 1}).resident() || !cache.rows.at({0, 8, 0}).resident() ||
            cache.stats.downgrades != (repeat == 0) || cache.stats.hits != (repeat != 0))
            fail("stationary instant cache churned its balanced mips");
    }

    cache = {};
    levels->at(1).clear();
    FrameTextureCapture sparse(palette);
    sparse.record(0, 7, texture, 1);
    cache.update(sparse.finish(), 16, 0);
    cache.update({}, 1, 0);
    if (cache.rows.contains({0, 7, 2}) || !cache.rows.at({0, 7, 3}).resident() || cache.stats.downgrades != 1)
        fail("cache reduction invented an absent mip");
}
} // namespace

void test_frame_texture_cache()
{
    test_mip_pressure();
    const FrameTextureKey base{0, 3, 0}, mip{0, 3, 1}, other{1, 3, 1}, large{0, 1, 0};
    const auto frame = [&](std::initializer_list<FrameTextureKey> keys) {
        FrameTextureList list;
        for (const auto& key : keys)
        {
            auto& row = list.rows[key];
            row.width = row.height = key == large ? 16 : 8 >> key.mip;
            row.pixels = 10;
            list.total_bytes += row.bytes();
        }
        return list;
    };
    FrameTextureCache cache;
    cache.update(frame({base, mip}), 80, 0);
    if (cache.stats.misses != 2 || cache.stats.hits || cache.stats.requested_bytes != 80 || cache.used_bytes != 80)
        fail("cold texture cache did not count each mip once");
    cache.update(frame({base, mip}), 80, 1);
    if (cache.stats.hits != 2 || cache.stats.misses || cache.stats.requested_bytes)
        fail("warm texture cache requested bytes");
    cache.update(frame({base}), 80, 2);
    if (!cache.rows.at(mip).resident() || cache.rows.at(mip).pixels || cache.used_bytes != 80)
        fail("offscreen texture was not retained");
    cache.update(frame({other, large}), 80, 3);
    if (cache.stats.misses != 2 || cache.stats.requested_bytes != 272 || cache.stats.evictions != 1 ||
        cache.stats.bypasses != 1 || cache.rows.contains(mip) || !cache.rows.at(base).resident() ||
        !cache.rows.at(other).resident() || cache.rows.at(large).resident() || cache.used_bytes != 80)
        fail("texture cache did not respect LRU, catalog identity or oversize bypass");
    cache.update(frame({base, mip, other}), 80, 4);
    if (cache.stats.hits != 2 || cache.stats.misses != 1 || cache.stats.requested_bytes != 16 ||
        !cache.rows.at(base).hit || cache.rows.at(base).resident() || cache.used_bytes != 32)
        fail("texture cache confused frame-start hits with final residency");
    cache.replay_cold(0);
    if (cache.stats.bypasses != 3 || cache.stats.requested_bytes != 96 || cache.resident_count || cache.used_bytes)
        fail("zero-sized texture cache retained an image");
    cache.replay_cold(96);
    if (cache.stats.misses != 3 || cache.resident_count != 3 || cache.used_bytes != 96)
        fail("texture cache resize did not replay the current frame cold");
    cache.update({}, 96, 5);
    if (cache.stats.hits || cache.stats.misses || cache.stats.requested_bytes || cache.used_bytes != 96)
        fail("empty frame changed the texture cache");
    auto replaced = frame({mip});
    replaced.rows.at(mip).name = "rebound";
    cache.update(std::move(replaced), 96, 6);
    if (cache.stats.misses != 1 || cache.stats.requested_bytes != 16)
        fail("rebound cache entry counted as a hit");
}

} // namespace quake_bsp_reference
