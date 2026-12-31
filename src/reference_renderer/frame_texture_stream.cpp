#include "frame_textures.hpp"
#include "instrumentation.hpp"

#include <cstdio>

namespace quake_bsp_reference {

namespace {
using Family = std::pair<unsigned, std::string>;

// Price a quality upgrade for the whole observed cycle. Charging only the
// current frame would evict the preceding frames on each 5 Hz transition.
// The allowance never queues data for a frame that isn't on screen.
struct AnimationBudget
{
    unsigned visible{}, dormant{};
    std::uint64_t quality{}, reserved{};
    std::array<FrameTextureRow*, 10> residents{};

    std::uint64_t extra(std::uint64_t bytes) const
    {
        return bytes > quality ? bytes * dormant - reserved : 0;
    }

    void protect()
    {
        std::ranges::sort(residents, std::greater{}, [](const auto* row) { return row ? row->last_use : 0; });
        for (auto* row : residents)
        {
            if (!row || reserved < quality)
                break;
            row->keep_bytes = quality;
            reserved -= quality;
        }
    }
};

std::map<FrameTextureRow*, AnimationBudget*> plan_animations(
    std::map<FrameTextureKey, FrameTextureRow>& rows,
    std::map<Family, unsigned>& observed,
    std::map<Family, AnimationBudget>& families,
    std::uint64_t& capacity)
{
    std::map<FrameTextureRow*, AnimationBudget*> active;
    std::uint64_t spare = capacity;
    for (auto it = rows.begin(); it != rows.end();)
    {
        const auto first = it;
        const auto& key = first->first;
        FrameTextureRow* finest = nullptr;
        FrameTextureRow* minimum = nullptr;
        do
        {
            auto& row = it->second;
            row.keep_bytes = 0;
            if (row.coverage)
                minimum = &row;
            if (!finest && row.resident())
                finest = &row;
            ++it;
        } while (it != rows.end() && it->first.catalog == key.catalog && it->first.id == key.id);
        if (minimum)
            spare -= std::min(spare, minimum->bytes());
        const std::string_view name = first->second.name;
        if (name.size() <= 2 || name[0] != '+' || name[1] < '0' || name[1] > '9')
            continue;
        auto& family = families[{key.catalog, std::string(name.substr(2))}];
        const auto digit = static_cast<unsigned>(name[1] - '0');
        if (minimum)
        {
            // A transfer can outlast the 5 Hz frame and be cancelled.
            // Don't sacrifice its only displayed preview on the way up.
            minimum->keep_bytes = minimum->bytes();
            family.quality = minimum->bytes();
            family.visible |= 1U << digit;
            for (auto level = first; level != it; ++level)
                active.emplace(&level->second, &family);
        }
        else if (finest)
            family.residents[digit] = finest;
    }

    // Drop history when the numbered animation leaves the view. In
    // particular, a latched +a switch releases the old rotation immediately.
    std::map<Family, unsigned> next;
    for (auto& [name, family] : families)
        if (family.visible)
        {
            const auto seen = observed[name] | family.visible;
            next.emplace(name, seen);
            family.dormant = static_cast<unsigned>(std::popcount(seen & ~family.visible));
            for (unsigned index = 0; index < family.residents.size(); ++index)
                if (!(seen & ~family.visible & (1U << index)))
                    family.residents[index] = nullptr;
            const auto count = std::min<std::uint64_t>(family.dormant, spare / family.quality);
            family.reserved = count * family.quality;
            spare -= family.reserved;
            capacity -= family.reserved;
        }
    observed = std::move(next);
    return active;
}
} // namespace

void FrameTextureCache::schedule(std::uint64_t capacity)
{
    stats.evictions += transfer.evictions;
    stats.downgrades += transfer.downgrades;
    stats.transferred_bytes = transfer.delivered;
    const auto active = transfer.reserved ? std::optional{transfer.queue.front()} : std::nullopt;
    transfer.queue.clear();
    std::vector<FrameTextureKey> candidates;
    for (auto& [key, row] : rows)
    {
        row.target = row.queued = false;
        row.mip_gap = 0;
        if (row.coverage && row.bytes() <= capacity)
            candidates.push_back(key);
        if (!row.pixels)
            continue;
        if (row.displayed_mip < 0)
            stats.flat_pixels += row.pixels;
        else if (row.displayed_mip > static_cast<int>(key.mip))
            stats.coarse_pixels += row.pixels;
    }

    // Keep RAM admission independent of the current shortfall. Otherwise
    // filling a miss can make the cache immediately discard it for a rival.
    std::stable_sort(candidates.begin(), candidates.end(), [&](auto a, auto b) {
        if (a.mip != b.mip)
            return a.mip > b.mip;
        const auto& left = rows.at(a);
        const auto& right = rows.at(b);
        // A terminal image (e.g. an M0-only external brush) has no
        // fallback. Give it first claim over an upgrade at the same mip.
        const bool first_a = left.next_mip(a.mip) == a.mip;
        const bool first_b = right.next_mip(b.mip) == b.mip;
        if (first_a != first_b)
            return first_a;
        if (a == active || b == active)
            return a == active && b != active;
        return left.coverage * right.bytes() > right.coverage * left.bytes();
    });
    // Plan the same final working set on cold and warm frames. Upgrading
    // may replace a temporary preview, never a separately demanded mip.
    auto remaining = capacity;
    std::map<Family, AnimationBudget> families;
    const auto animations = plan_animations(rows, observed_frames_, families, remaining);
    for (const auto& key : candidates)
    {
        auto& row = rows.at(key);
        FrameTextureRow* previous = nullptr;
        for (auto coarser = key; ++coarser.mip <= 3;)
        {
            const auto it = rows.find(coarser);
            if (it != rows.end() && it->second.target)
            {
                if (!it->second.pixels)
                    previous = &it->second;
                break;
            }
        }
        const auto animation = animations.find(&row);
        const auto extra = animation == animations.end() ? 0 : animation->second->extra(row.bytes());
        const auto cost = extra + row.bytes() - (previous && !previous->keep_bytes ? previous->bytes() : 0);
        if (cost > remaining)
        {
            row.keep_bytes = 0;
            continue;
        }
        if (previous)
            previous->target = false;
        row.target = true;
        remaining -= cost;
        if (extra)
        {
            animation->second->quality = row.bytes();
            animation->second->reserved += extra;
        }
    }
    for (auto& [name, family] : families)
        if (family.reserved)
            family.protect();

    // Mark each missing chain only as far as its nearest usable preview.
    // Shared intermediates have one queue entry and pay one seek and payload.
    for (auto key : candidates)
        if (rows.at(key).target)
            for (; key.mip <= 3; ++key.mip)
            {
                const auto it = rows.find(key);
                if (it == rows.end() || !it->second.coverage)
                    continue;
                auto& row = it->second;
                if (row.resident() || row.queued)
                    break;
                row.queued = true;
                if (key == active)
                    break;
            }
    // Walk the planned upgrades from the displayed fallback to each actual
    // request. Price the next step as if the preceding step had arrived,
    // since advance() can finish several images before the next render.
    // Flat is one level coarser than M3. A shared step helps the most
    // undersampled of its users, even if its ideal image cannot fit in RAM.
    for (const auto& [key, request] : rows)
    {
        if (!request.pixels || request.hit)
            continue;
        unsigned from = request.displayed_mip < 0 ? 4U : static_cast<unsigned>(request.displayed_mip);
        for (auto level = from; level > key.mip;)
        {
            const auto it = rows.find({key.catalog, key.id, --level});
            if (it == rows.end() || !it->second.queued)
                continue;
            auto& step = it->second;
            step.mip_gap = std::max(step.mip_gap, from - key.mip);
            from = level;
        }
    }
    for (const auto& key : candidates)
        if (rows.at(key).queued)
            transfer.queue.push_back(key);
    // Equal gaps retain the coarser-first, pixels-per-byte admission order.
    std::stable_sort(transfer.queue.begin(), transfer.queue.end(), [&](auto a, auto b) {
        return rows.at(a).mip_gap > rows.at(b).mip_gap;
    });
    if (active)
    {
        const auto found = std::ranges::find(transfer.queue, *active);
        if (found != transfer.queue.end())
            std::rotate(transfer.queue.begin(), found, found + 1);
        else
        {
            transfer.reserved = 0;
            transfer.payload_bytes = transfer.setup_seconds = 0;
        }
    }
}

// A local reduction can also supply a later step of this chain.
// Stop at the next independently requested target or resident.
bool FrameTextureCache::transfer_needed(FrameTextureKey key) const
{
    for (;;)
    {
        if (const auto it = rows.find(key); it != rows.end())
        {
            if (it->second.resident())
                return false;
            if (it->second.target)
                return true;
        }
        if (!key.mip)
            return false;
        --key.mip;
    }
}

double FrameTextureCache::advance(double seconds, std::uint64_t capacity, const TextureLink& link)
{
    transfer.delivered = transfer.completed = transfer.evictions = transfer.downgrades = 0;
    if (!link.enabled || link.kib_per_second <= 0)
        return 0;
    const double rate = link.kib_per_second * 1024.0;
    // One seek and one payload at a time. Never bank idle link time for
    // requests that will only become known after drawing the next frame.
    while (seconds > 0 && !transfer.queue.empty())
    {
        auto& row = rows.at(transfer.queue.front());
        if (!transfer.reserved)
        {
            // Write directly into reserved cache space. The previous frame's
            // target fits in RAM, so any required victims are outside it.
            if (transfer_needed(transfer.queue.front()))
                trim(capacity - row.bytes(), &transfer.queue.front());
            if (!transfer_needed(transfer.queue.front()))
            {
                transfer.queue.erase(transfer.queue.begin());
                continue;
            }
            transfer.reserved = row.bytes();
        }
        const auto wait = std::max(0.0, link.latency_ms / 1000.0 - transfer.setup_seconds);
        transfer.setup_seconds += std::min(seconds, wait);
        if (seconds <= wait)
            return 0;
        seconds -= wait;
        const auto before = static_cast<std::uint64_t>(transfer.payload_bytes);
        const double needed = (static_cast<double>(transfer.reserved) - transfer.payload_bytes) / rate;
        if (seconds + 1e-12 < needed)
        {
            transfer.payload_bytes += seconds * rate;
            transfer.delivered += static_cast<std::uint64_t>(transfer.payload_bytes) - before;
            return 0;
        }
        seconds -= needed;
        transfer.delivered += transfer.reserved - before;
        ++transfer.completed;
        used_bytes += transfer.reserved;
        ++resident_count;
        row.last_use = ++sequence_;
        transfer.reserved = 0;
        transfer.payload_bytes = transfer.setup_seconds = 0;
        transfer.queue.erase(transfer.queue.begin());
    }
    // A drained queue leaves time for pending gameplay reads. Time spent
    // seeking or transferring a fractional byte is already consumed.
    return std::max(0.0, seconds);
}

bool FrameTexturePanel::apply(const ReferenceTextureControls& update, bool& mipmaps)
{
    // Apply the same cold-start transitions as the widgets. Tuning the
    // link or changing the table alone must not create another frame.
    bool redraw = false;
    if (reset_pending_)
    {
        clear();
        redraw = true;
    }
    if (update.mipmaps && mipmaps != *update.mipmaps)
    {
        mipmaps = *update.mipmaps;
        redraw = true;
    }
    if (update.frame_textures && open != *update.frame_textures)
    {
        open = *update.frame_textures;
        redraw = true;
    }
    if (update.reset || (update.capacity_kib && *update.capacity_kib != capacity_kib_) ||
        (update.shared_traffic && *update.shared_traffic != shared_) ||
        (update.streaming && *update.streaming != link_.enabled))
    {
        capacity_kib_ = update.capacity_kib.value_or(capacity_kib_);
        link_.enabled = update.streaming.value_or(link_.enabled);
        shared_ = update.shared_traffic.value_or(shared_);
        clear();
        redraw = true;
    }
    show_resident_ = update.show_resident.value_or(show_resident_);
    link_.kib_per_second = update.kib_per_second.value_or(link_.kib_per_second);
    link_.latency_ms = update.latency_ms.value_or(link_.latency_ms);
    draws_per_second_ = update.rom_draws_per_second.value_or(draws_per_second_);
    bsp_reserve_percent_ = update.bsp_reserve_percent.value_or(bsp_reserve_percent_);
    applied_command_ = update.id;
    return redraw;
}

Json FrameTexturePanel::settings(bool mipmaps) const
{
    return {{"commandId", applied_command_}, {"mipmaps", mipmaps}, {"frameTextures", open},
            {"cacheKiB", capacity_kib_}, {"cacheView", show_resident_ ? "resident" : "frame"},
            {"streaming", link_.enabled}, {"sharedTraffic", shared_},
            {"romDrawsPerSecond", draws_per_second_}, {"bspReservePercent", bsp_reserve_percent_},
            {"kibPerSecond", link_.kib_per_second}, {"latencyMs", link_.latency_ms}};
}

void FrameTexturePanel::elapse(double seconds)
{
    if (open && link_.enabled)
        elapsed_ += seconds;
}

const FrameTextureCache* FrameTexturePanel::prepare(std::string_view map, std::optional<std::uint16_t> tick)
{
    if (!open)
        return nullptr;
    if (reset_pending_ || map_ != map)
    {
        clear();
        map_ = map;
    }
    if (!link_.enabled)
        return nullptr;
    if (tick && last_tick_)
        elapsed_ = static_cast<std::uint16_t>(*tick - *last_tick_) / 60.0988118623484;
    last_tick_ = tick;
    double seconds = std::exchange(elapsed_, 0.0);
    auto* shared = traffic();
    if (shared)
        seconds = shared->advance(seconds, link_.kib_per_second, draws_per_second_,
                                  cache_.transfer.queue.empty() ? 0U : static_cast<unsigned>(bsp_reserve_percent_));
    const auto unused = cache_.advance(seconds, capacity(), link_);
    if (shared)
        shared->return_unused(unused, link_.kib_per_second, cache_.transfer.delivered);
    return &cache_;
}

Json FrameTexturePanel::transfer_inspection() const
{
    const auto& job = cache_.transfer;
    Json result = {{"enabled", link_.enabled}, {"kibPerSecond", link_.kib_per_second},
                   {"latencyMs", link_.latency_ms}, {"pendingReset", reset_pending_},
                   {"queued", job.queue.size()}, {"reservedBytes", job.reserved},
                   {"transferredBytes", job.delivered}, {"completed", job.completed},
                   {"flatPixels", cache_.stats.flat_pixels}, {"coarsePixels", cache_.stats.coarse_pixels}};
    if (link_.enabled && shared_ && !map_.empty())
        result["traffic"] = traffic_.frame.inspection(job.delivered);
    if (!job.queue.empty())
    {
        const auto key = job.queue.front();
        const auto& row = cache_.rows.at(key);
        result["next"] = {{"catalog", key.catalog}, {"id", key.id}, {"mip", key.mip}, {"name", row.name},
                          {"mipGap", row.mip_gap}, {"bytes", row.bytes()},
                          {"loadedBytes", static_cast<std::uint64_t>(job.payload_bytes)},
                          {"setupMs", job.setup_seconds * 1000}};
    }
    return result;
}

void FrameTexturePanel::draw_link_controls(ReferenceControlLayout* layout)
{
    if (layout)
        layout->begin_row("stream");
    ImGui::Checkbox("MSU-1", &next_streaming_);
    if (layout)
        layout->add_item("cacheStream");
    ImGui::SetItemTooltip("Start with the smallest available mip, then refine toward the requested level.\n"
                          "Each preview uses cache space, bandwidth and its own seek.");
    ImGui::SameLine();
    const float available = ImGui::GetContentRegionAvail().x;
    ImGui::SetNextItemWidth(std::max(80.0F, available * 0.55F));
    ImGui::SliderInt("##speed", &link_.kib_per_second, 0, 2048, "%d KiB/s",
                     ImGuiSliderFlags_Logarithmic | ImGuiSliderFlags_AlwaysClamp);
    if (layout)
        layout->add_item("cacheSpeed");
    ImGui::SetItemTooltip("Effective MSU-1 to RAM bandwidth. Zero stalls the link. Ctrl+click to type.");
    ImGui::SameLine();
    ImGui::SetNextItemWidth(-1);
    ImGui::SliderInt("##latency", &link_.latency_ms, 0, 100, "%d ms / mip", ImGuiSliderFlags_AlwaysClamp);
    if (layout)
        layout->add_item("cacheLatency");
    ImGui::SetItemTooltip("Startup delay for each image, before payload bytes move. Ctrl+click to type.");
    if (!link_.enabled)
        return;

    const auto& job = cache_.transfer;
    ImGui::TextColored({0.52F, 0.82F, 1, 1}, "Loaded %llu B  Queue %zu  Coarse %u px  Flat %u px",
                       static_cast<unsigned long long>(job.delivered), job.queue.size(),
                       cache_.stats.coarse_pixels, cache_.stats.flat_pixels);
    ImGui::SetItemTooltip("Payload bytes this frame. %u images completed. Queue includes the current transfer.",
                          job.completed);
    char progress[96];
    float fraction = 0;
    if (!job.queue.empty())
    {
        const auto key = job.queue.front();
        const auto& row = cache_.rows.at(key);
        fraction = static_cast<float>(job.payload_bytes / static_cast<double>(row.bytes()));
        const char* phase = !link_.kib_per_second ? "Stalled" :
                            traffic() && !traffic_.frame.available && traffic_.frame.pending() ? "Waiting" :
                            job.setup_seconds * 1000 < link_.latency_ms ? "Seek" : "Load";
        std::snprintf(progress, sizeof(progress), "%s  %s M%u  Gap %u  %llu / %llu B",
                      phase, row.name.c_str(), key.mip, row.mip_gap,
                      static_cast<unsigned long long>(job.payload_bytes), static_cast<unsigned long long>(row.bytes()));
    }
    else
        std::snprintf(progress, sizeof(progress), "%s",
                      cache_.stats.misses ? "Idle   Remaining images exceed budget" : "Idle   No transfers pending");
    ImGui::PushStyleColor(ImGuiCol_PlotHistogram, IM_COL32(49, 99, 161, 255));
    ImGui::ProgressBar(fraction, {-1, 0}, progress);
    ImGui::PopStyleColor();
    ImGui::SetItemTooltip("Gap is the number of levels behind the requested mip before this load.\n"
                          "Flat counts as M4. The largest gap goes first after the current transfer.\n"
                          "%llu bytes reserved in the cache. Partial images cannot be sampled.",
                          static_cast<unsigned long long>(job.reserved));
}

namespace {
void test_switch_pressure()
{
    // E1M2's four 48x48 shoot-switch images rotate every 12 video ticks.
    // A competing surface leaves enough room for M1 and every sibling's
    // M3, but M0 would lose a preview before its replacement could arrive.
    const TextureLink link{true, 25, 2};
    constexpr unsigned capacity = 8 * 1024;
    FrameTextureCache cache;
    MipTexture wall{"stone", 72, 80, std::vector<std::uint8_t>(5760, 1), true};
    MipTexture button{"+0shoot", 48, 48, std::vector<std::uint8_t>(2304, 2), true};
    auto levels = std::make_shared<MipTexture::LowerLevels>();
    levels->at(0).assign(576, 3);
    levels->at(1).assign(144, 4);
    levels->at(2).assign(36, 5);
    button.lower_levels = levels;
    std::array<Rgb, 256> palette{};
    const auto render = [&](unsigned id) {
        FrameTextureCapture capture(palette, &cache);
        capture.record(0, 0, wall, 0);
        if (id)
        {
            button.name[1] = id == 5 ? 'a' : static_cast<char>('0' + id - 1);
            capture.record(1, id, button, 0);
        }
        cache.update(capture.finish(), capacity, 0, true);
        if (cache.used_bytes + cache.transfer.reserved > capacity)
            fail("switch animation exceeded the cache");
    };
    render(0);
    cache.advance(1, capacity, link);
    unsigned reductions = 0;
    for (unsigned tick = 0; tick < 144; ++tick)
    {
        // A saturated gameplay link leaves the reserved 25% of 25 KiB/s.
        cache.advance(0.25 / 60.0988118623484, capacity, link);
        const auto id = 1 + tick / 12 % 4;
        render(id);
        reductions += cache.stats.downgrades;
        if (tick >= 48)
        {
            // A redundant M3 can be dropped while that frame retains M1.
            unsigned available = 0;
            for (const auto& [key, row] : cache.rows)
                if (key.id && row.resident())
                    available |= 1U << key.id;
            if (cache.stats.flat_pixels || available != 0x1e)
                fail("rotating animation lost a previously displayed frame");
        }
        if (tick >= 96 && (cache.rows.at({0, id, 0}).displayed_mip != 1 ||
                           !cache.transfer.queue.empty() || cache.transfer.delivered))
            fail("warm animation kept streaming upgrades that could not survive the cycle");
    }
    if (!reductions)
        fail("switch fixture did not exercise cache pressure");
    render(5);
    cache.advance(1, capacity, link);
    render(5);
    if (!cache.rows.at({0, 5, 0}).resident())
        fail("latched alternate inherited a numbered animation budget");
    render(1);
    cache.advance(1, capacity, link);
    render(1);
    if (!cache.rows.at({0, 1, 0}).resident())
        fail("single observed frame paid for unseen animation siblings");
}
} // namespace

void test_frame_texture_stream()
{
    test_switch_pressure();
    const FrameTextureKey base{0, 1, 0}, lower{0, 1, 1}, other{1, 1, 0};
    std::array<Rgb, 256> palette{};
    palette[10] = {220, 70, 40};
    MipTexture wall{"wall", 8, 8, std::vector<std::uint8_t>(64, 10), true};
    const auto other_wall = wall;
    auto levels = std::make_shared<MipTexture::LowerLevels>();
    levels->at(0).assign(16, 20);
    wall.lower_levels = levels;
    FrameTextureCache cache;
    TextureLink link{true, 1, 10};
    auto render = [&](bool want_base, bool want_lower, bool want_other, std::uint64_t capacity = 80) {
        FrameTextureCapture capture(palette, &cache);
        std::uint8_t shown{};
        if (want_base)
        {
            const auto* row = capture.record(0, 1, wall, 0);
            ExactTextureSample sample{99, 0, 1, 1, false, 99, 1};
            const int displayed = capture.source(1, wall, 0, sample, 0.0);
            shown = sample.index;
            if (!row || row->displayed_mip != displayed || sample.turbulent_index != shown)
                fail("source transfer fallback differs from the frame list");
        }
        if (want_lower)
            capture.record(2, 1, wall, 1);
        if (want_other)
            capture.record(3, 1, other_wall, 0, 1);
        cache.update(capture.finish(), capacity, 0, true);
        if (cache.used_bytes + cache.transfer.reserved > capacity)
            fail("in-flight texture escaped cache capacity");
        return shown;
    };
    cache.advance(3, 80, link);
    if (render(true, true, false) != 10 || cache.transfer.queue.size() != 2 || cache.stats.flat_pixels != 3 ||
        cache.transfer.queue.front() != lower || cache.used_bytes)
        fail("cold texture transfer did not start flat");
    cache.advance(0.009, 80, link);
    if (render(true, true, false) != 10 || cache.transfer.delivered || cache.transfer.reserved != 16)
        fail("texture arrived before seek completion");
    cache.advance(0.001 + 15.5 / 1024, 80, link);
    if (render(true, true, false) != 10 || cache.transfer.delivered != 15 || cache.used_bytes)
        fail("partial texture became visible");
    link.kib_per_second = 0;
    cache.advance(9, 80, link);
    if (render(true, true, false) != 10 || cache.transfer.delivered || cache.transfer.queue.size() != 2)
        fail("zero bandwidth did not stall texture loading");
    link.kib_per_second = 1;
    cache.advance(0.5 / 1024 + 0.010 + 8.25 / 1024, 80, link);
    if (render(true, true, false) != 20 || cache.stats.coarse_pixels != 2 || cache.stats.hits != 1 ||
        cache.transfer.delivered != 9 || cache.transfer.completed != 1 || cache.used_bytes != 16 ||
        cache.transfer.reserved != 64 || cache.transfer.queue.empty() || cache.transfer.queue.front() != base)
        fail("coarse texture fallback or transfer carry is incorrect");
    cache.advance(55.75 / 1024, 80, link);
    if (render(true, true, false) != 99 || cache.stats.hits != 2 || cache.used_bytes != 80 ||
        !cache.transfer.queue.empty())
        fail("completed texture transfer did not restore the exact image");
    render(false, true, true);
    cache.advance(0.02, 80, link);
    render(false, true, true);
    if (cache.transfer.queue.empty() || cache.transfer.queue.front() != other ||
        cache.stats.evictions || cache.stats.downgrades != 1 || cache.used_bytes != 16)
        fail("transfer reservation did not merge an idle image into its existing mip");
    render(true, true, true);
    if (!cache.transfer.reserved || cache.transfer.queue.empty() || cache.transfer.queue.front() != other)
        fail("new demand interrupted a visible transfer");
    render(false, false, false);
    if (cache.transfer.reserved || !cache.transfer.queue.empty())
        fail("obsolete transfer retained its reservation");
    cache = {};
    render(true, true, true, 16);
    cache.advance(1, 16, link);
    if (render(true, true, true, 16) != 20 || !cache.transfer.queue.empty() || cache.stats.bypasses != 2 ||
        cache.stats.flat_pixels != 1 || cache.stats.coarse_pixels != 2)
        fail("oversized image displaced its usable fallback or crossed catalogs");
    cache = {};
    render(true, true, true, 80);
    cache.advance(1, 80, link);
    render(true, true, true, 80);
    if (!cache.transfer.queue.empty() || cache.transfer.completed != 2 || cache.used_bytes != 80)
        fail("static oversubscribed view churned the transfer queue");

    // Demand only the original. Charge all real intermediate levels, even
    // though none of them contribute to the exact frame demand.
    levels->at(1).assign(4, 30);
    levels->at(2).assign(1, 40);
    cache = {};
    if (render(true, false, false, 85) != 40 || cache.transfer.queue.size() != 4 ||
        cache.transfer.queue.front().mip != 3 || cache.stats.requested_bytes != 64 || cache.frame_bytes != 64)
        fail("fine-only demand did not enqueue a smallest-first preview chain");
    for (int level = 3; level >= 0; --level)
    {
        const unsigned bytes = 64U >> (2 * level);
        cache.advance(0.010 + bytes / 1024.0, 85, link);
        const auto color = render(true, false, false, 85);
        if (cache.transfer.completed != 1 || cache.transfer.delivered != bytes ||
            cache.rows.at(base).displayed_mip != level || color != (level ? 10 + level * 10 : 99) ||
            cache.stats.coarse_pixels != (level ? 2U : 0U))
            fail("progressive mip transfer skipped a level or charged the wrong payload");
    }
    if (cache.used_bytes != 85 || !cache.transfer.queue.empty())
        fail("completed mip chain requeued a preview");
    cache = {};
    FrameTextureCapture full(palette);
    full.record(0, 1, wall, 0);
    cache.update(full.finish(), 64, 0);
    render(false, true, false, 64);
    if (cache.advance(1, 64, link) != 1 || cache.transfer.completed || cache.transfer.delivered ||
        cache.transfer.downgrades != 1 || cache.used_bytes != 16 || !cache.rows.at(lower).resident() ||
        !cache.transfer.queue.empty())
        fail("local mip reduction charged for an obsolete transfer chain");
    cache = {};
    render(true, false, false, 16);
    cache.advance(1, 16, link);
    if (render(true, false, false, 16) != 20 || cache.transfer.delivered != 21 ||
        !cache.transfer.queue.empty() || cache.used_bytes != 16)
        fail("oversized fine mip did not settle on the best fitting preview");

    // The second texture covers more pixels. Its cheaper, coarser image
    // must not outrank a larger gap on the first texture.
    const FrameTextureKey a3{0, 1, 3}, a2{0, 1, 2}, b3{0, 2, 3}, b2{0, 2, 2};
    const TextureLink instant_seek{true, 1, 0};
    const auto mixed = [&](unsigned a, unsigned b, std::uint64_t capacity, bool shared = false) {
        FrameTextureCapture frame(palette, &cache);
        frame.record(0, 1, wall, a);
        if (shared)
            frame.record(1, 1, wall, 2);
        for (unsigned pixel = 2; pixel < 12; ++pixel)
            frame.record(pixel, 2, wall, b);
        cache.update(frame.finish(), capacity, 0, true);
    };
    cache = {};
    mixed(0, 2, 128, true);
    if (cache.transfer.queue != std::vector{a3, a2, b3, lower, b2, base} ||
        cache.rows.at(a3).mip_gap != 4 || cache.rows.at(a2).mip_gap != 3 ||
        cache.rows.at(b3).mip_gap != 2 || cache.rows.at(lower).mip_gap != 2)
        fail("cold mip queue ignored the ideal level or duplicated a shared preview");
    cache.advance(6.0 / 1024, 128, instant_seek);
    mixed(0, 2, 128, true);
    if (cache.transfer.completed != 3 || cache.rows.at(base).displayed_mip != 2 ||
        cache.rows.at(b2).displayed_mip != 3 || cache.transfer.queue != std::vector{lower, b2, base})
        fail("two levels behind did not beat a cheaper one-level upgrade");
    cache.advance(1.0 / 1024, 128, instant_seek);
    mixed(0, 0, 128);
    if (cache.transfer.queue.front() != lower || cache.transfer.payload_bytes != 1 ||
        cache.transfer.queue.at(1) != b2 || cache.rows.at(b2).mip_gap != 3)
        fail("changed ideal mip interrupted the active transfer or left stale priorities");
    cache.advance(15.0 / 1024, 128, instant_seek);
    mixed(0, 0, 128);
    if (cache.transfer.queue.front() != b2 || cache.rows.at(base).mip_gap != 1)
        fail("completed mip did not yield to the larger remaining gap");

    cache = {};
    mixed(0, 2, 20);
    if (cache.transfer.queue != std::vector{a3, a2, b3, lower, b2})
        fail("RAM admission hid an oversized request's actual mip gap");
    cache.advance(1, 20, instant_seek);
    mixed(0, 2, 20);
    if (cache.used_bytes != 20 || !cache.transfer.queue.empty() || cache.rows.at(base).displayed_mip != 1)
        fail("mip priorities churned a stationary constrained view");

    cache = {};
    levels->at(1).clear();
    render(true, true, false);
    if (cache.rows.at(lower).mip_gap != 3 || cache.rows.at(base).mip_gap != 1)
        fail("absent level distorted the mip distance");
    cache.advance(1, 80, link);
    if (render(true, true, false) != 99 || cache.transfer.delivered != 81 || cache.transfer.completed != 3 ||
        !cache.transfer.queue.empty() || cache.used_bytes != 80)
        fail("preview queue duplicated a requested level or synthesized a missing mip");
    cache = {};
    FrameTextureCapture capture(palette, &cache);
    capture.record(0, 1, wall, 0);
    capture.record(0, 2, wall, 0);
    capture.record(1, 3, wall, 0);
    cache.update(capture.finish(), 256, 0, true);
    if (cache.transfer.queue.size() != 6 || cache.transfer.queue[0].id != 2 ||
        cache.transfer.queue[0].mip != 3 || cache.transfer.queue[1].mip != 3 ||
        cache.transfer.queue[2].mip != 1)
        fail("hidden owner or fine image displaced a visible preview");

    cache = {};
    render(false, false, true);
    if (cache.advance(0.005, 80, link) != 0 || cache.advance(0.010, 80, link) != 0 ||
        std::abs(cache.advance(0.125, 80, link) - (0.130 - 64.0 / 1024)) > 1e-10)
        fail("BSP queue returned time spent on a partial seek or payload");
}

} // namespace quake_bsp_reference
