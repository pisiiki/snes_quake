#include "frame_textures.hpp"
#include "instrumentation.hpp"
#include "turbulence.hpp"
#include "viewport.hpp"

#include <cstdio>

namespace quake_bsp_reference {

FrameTextureCapture::FrameTextureCapture(const std::array<Rgb, kQuakePaletteColors>& palette,
                                         const FrameTextureCache* stream)
:
previous_(active),
stream_(stream),
palette_(std::make_shared<FrameTextureRow::Palette>()),
owners_(kLogicalPixels)
{
    std::ranges::transform(palette, palette_->begin(), [](const auto& color) {
        return IM_COL32(color.r, color.g, color.b, 255);
    });
    active = this;
}

FrameTextureCapture::~FrameTextureCapture()
{
    active = previous_;
}

bool FrameTextureCapture::resident(FrameTextureKey key, const MipTexture& texture) const
{
    if (!stream_)
        return true;
    const auto found = stream_->rows.find(key);
    if (found == stream_->rows.end())
        return false;
    const auto& row = found->second;
    return row.resident() && row.name == texture.name && row.width == (texture.width >> key.mip) &&
           row.height == (texture.height >> key.mip);
}

void FrameTextureRow::make_preview(std::span<const std::uint8_t> indices)
{
    if (indices.size() != bytes())
        fail("frame texture mip size mismatch");
    preview.reserve(indices.size());
    for (const auto index : indices)
        preview.push_back((*palette)[index]);
}

auto FrameTextureCapture::image(FrameTextureKey key, const MipTexture& texture) -> decltype(list_.rows)::iterator
{
    auto [it, inserted] = list_.rows.try_emplace(key);
    if (inserted)
    {
        // Packed brush images may die with the local world copy.
        auto& row = it->second;
        row.name = texture.name;
        row.width = texture.width >> key.mip;
        row.height = texture.height >> key.mip;
        row.palette = palette_;
        row.levels = texture.lower_levels;
        row.make_preview(key.mip ? texture.lower_levels->at(key.mip - 1) : texture.level_zero);
    }
    return it;
}

const FrameTextureRow* FrameTextureCapture::record(
    std::size_t pixel, std::size_t id, const MipTexture& texture, unsigned mip, unsigned catalog
)
{
    if (active_viewport_layout == ViewportLayout::IntermissionTail)
    {
        // Only the bottom strip of the second, overlapping raster is presented.
        pixel += intermission_shift(active_render_scale) * kLogicalWidth;
        const auto row = static_cast<int>(pixel / kLogicalWidth);
        const int scale = active_render_scale == RenderScale::X2 ? 2 : 3;
        if (row < render_height() || row * scale >= kIntermissionHeight)
            return nullptr;
    }
    const FrameTextureKey key{catalog, id, texture.sampled_level(mip)};
    if (last_ == list_.rows.end() || last_->first != key)
    {
        last_ = image(key, texture);
        auto& row = last_->second;
        if (!row.pixels)
        {
            row.displayed_mip = static_cast<int>(key.mip);
            if (stream_)
                for (unsigned level = key.mip + 1; level <= 3; ++level)
                    if (texture.sampled_level(level) == level)
                        image({catalog, id, level}, texture);
            if (stream_ && (!resident(key, texture) || stream_->rows.at(key).preview != row.preview))
            {
                row.displayed_mip = -1;
                for (unsigned level = key.mip + 1; level <= 3; ++level)
                    if (const FrameTextureKey coarse{catalog, id, level};
                        texture.sampled_level(level) == level && resident(coarse, texture) &&
                        stream_->rows.at(coarse).preview == list_.rows.at(coarse).preview)
                    {
                        row.displayed_mip = static_cast<int>(level);
                        break;
                    }
                if (row.displayed_mip < 0)
                {
                    // Model a palette index in the material descriptor. The
                    // same color serves every level of this texture.
                    const auto& swatch = texture.sampled_level(3) ? texture.lower_levels->at(2) : texture.level_zero;
                    std::array<unsigned, 256> counts{};
                    for (auto index : swatch)
                        ++counts[index];
                    row.flat_color = static_cast<std::uint8_t>(std::ranges::max_element(counts) - counts.begin());
                }
            }
        }
    }

    // Map node addresses stay stable as new textures enter the frame.
    auto*& previous = owners_.at(pixel);
    if (previous)
        --previous->pixels;
    previous = &last_->second;
    ++previous->pixels;
    return previous;
}

int FrameTextureCapture::source(std::size_t pixel, const MipTexture& texture, unsigned mip,
                                ExactTextureSample& sample, double surface_time, unsigned catalog)
{
    const auto* row = record(pixel, sample.texture_id, texture, mip, catalog);
    const auto requested = static_cast<int>(texture.sampled_level(mip));
    if (!row || row->displayed_mip == requested)
        return requested;
    if (row->displayed_mip < 0)
        sample.index = sample.turbulent_index = row->flat_color;
    else
    {
        const auto level = static_cast<unsigned>(row->displayed_mip);
        sample.index = texture.sample(wrapped_texel(sample.s, texture.width), wrapped_texel(sample.t, texture.height),
                                      level);
        sample.turbulent_index = sample.turbulent
            ? sample_source_turbulent_texture(texture, sample.s, sample.t, surface_time, level) : sample.index;
    }
    return row->displayed_mip;
}

FrameTextureList FrameTextureCapture::finish()
{
    // Stop recording before dropping hidden rows or transferring the map.
    active = previous_;
    const FrameTextureKey* previous = nullptr;
    for (const auto& [key, row] : list_.rows)
    {
        if (!row.pixels)
            continue;
        // Attribute previews only to the final owners. Keep the requested
        // image count and byte total independent of speculative transfers.
        if (stream_)
            for (unsigned level = key.mip; level <= 3; ++level)
            {
                auto it = list_.rows.find({key.catalog, key.id, level});
                if (it == list_.rows.end())
                    continue;
                it->second.coverage += row.pixels;
                if (level != key.mip && row.displayed_mip == static_cast<int>(level))
                    it->second.preview_pixels += row.pixels;
            }
        if (!previous || previous->id != key.id || previous->catalog != key.catalog)
            ++list_.texture_count;
        previous = &key;
        list_.total_bytes += row.bytes();
    }
    std::erase_if(list_.rows, [](const auto& entry) { return !entry.second.pixels && !entry.second.coverage; });
    return std::move(list_);
}

int FrameTexturePanel::view_width(int client_width) const
{
    if (!open)
        return client_width;
    return std::max(client_width - 404, std::min(client_width / 2, kLogicalWidth));
}

void FrameTexturePanel::clear()
{
    if (reset_pending_)
    {
        capacity_kib_ = next_capacity_kib_;
        link_.enabled = next_streaming_;
        shared_ = next_shared_;
    }
    cache_ = {};
    if (!map_.empty())
        traffic_ = {};
    map_.clear();
    elapsed_ = 0;
    last_tick_.reset();
    reset_pending_ = false;
    history_count_ = 0;
}

void FrameTexturePanel::remember_frame()
{
    if (history_count_ == history_.size())
        std::shift_left(history_.begin(), history_.end(), 1);
    else
        ++history_count_;
    history_[history_count_ - 1] = cache_.stats;
}

void FrameTexturePanel::update(FrameTextureList list, std::string_view map)
{
    if (map != map_)
    {
        clear();
        map_ = map;
    }
    if (traffic())
        traffic_.finish_draw();
    cache_.update(std::move(list), capacity(), ImGui::GetTime(), link_.enabled);
    cache_.stats.traffic = traffic_.frame;
    remember_frame();
}

Json FrameTexturePanel::inspection() const
{
    auto rows = Json::array();
    auto residents = Json::array();
    for (const auto& [key, row] : cache_.rows)
    {
        Json entry = {{"catalog", key.catalog}, {"id", key.id}, {"name", row.name}, {"mip", key.mip},
                      {"width", row.width}, {"height", row.height}, {"bytes", row.bytes()}, {"pixels", row.pixels},
                      {"hit", row.hit}, {"resident", row.resident()}};
        if (link_.enabled && row.pixels)
        {
            entry["displayedMip"] = row.displayed_mip;
            entry["queued"] = row.queued;
        }
        if (row.preview_pixels)
            entry["previewPixels"] = row.preview_pixels;
        if (row.resident())
            residents.push_back(entry);
        if (row.pixels)
            rows.push_back(std::move(entry));
    }
    const auto& stats = cache_.stats;
    return {{"textureCount", cache_.texture_count}, {"totalBytes", cache_.frame_bytes}, {"rows", std::move(rows)},
            {"cache", {{"capacityBytes", capacity()}, {"usedBytes", cache_.used_bytes},
                       {"hits", stats.hits}, {"misses", stats.misses}, {"requestedBytes", stats.requested_bytes},
                       {"evictions", stats.evictions}, {"downgrades", stats.downgrades},
                       {"bypasses", stats.bypasses},
                       {"view", show_resident_ ? "resident" : "frame"}, {"residents", std::move(residents)},
                       {"stream", transfer_inspection()}, {"controls", controls_}}}};
}

namespace {
constexpr ImVec4 mint{0.42F, 0.91F, 0.68F, 1};
constexpr ImVec4 amber{1, 0.73F, 0.35F, 1};
constexpr ImVec4 blue{0.52F, 0.82F, 1, 1};

constexpr std::array traffic_names{"Visibility", "UV contours", "Lightmaps", "Sprites", "Effects", "BSP mips"};
constexpr std::array traffic_colors{
    ImVec4{0.78F, 0.67F, 1, 1}, amber, ImVec4{1, 0.54F, 0.49F, 1}, blue, ImVec4{1, 0.64F, 0.85F, 1}, mint};

std::uint64_t sent_bytes(const TextureCacheStats& stats, std::size_t channel)
{
    return channel == msu_channels ? stats.transferred_bytes : stats.traffic.channels[channel].transferred;
}

void draw_history(std::span<const TextureCacheStats> frames, bool streaming, bool shared)
{
    // Keep the latest sample at the right edge, even during warmup.
    constexpr float height = 32;
    const auto origin = ImGui::GetCursorScreenPos();
    const float width = ImGui::GetContentRegionAvail().x;
    ImGui::Dummy({width, height});
    if (frames.empty() || !ImGui::IsItemVisible() || width <= 0)
        return;
    auto* draw = ImGui::GetWindowDrawList();
    draw->AddRectFilled(origin, ImGui::GetItemRectMax(), IM_COL32(29, 34, 41, 255), 3);
    const auto peak = std::ranges::max(frames, {}, &TextureCacheStats::requested_bytes).requested_bytes;
    constexpr auto count = TextureCacheStats::history_length;
    const float legend = width >= 300 ? 118.0F : 0.0F;
    if (legend)
    {
        char text[64];
        if (shared)
            std::snprintf(text, sizeof(text), "%zu frames\nLink usage", count);
        else
            std::snprintf(text, sizeof(text), "%zu frames\nPeak %llu B", count, static_cast<unsigned long long>(peak));
        draw->AddText({origin.x + 5, origin.y + 3}, IM_COL32(178, 197, 216, 255), text);
        draw->AddLine({origin.x + legend, origin.y}, {origin.x + legend, origin.y + height}, IM_COL32(70, 81, 93, 255));
    }
    const float step = (width - legend) / count;
    const float left = origin.x + width - step * static_cast<float>(frames.size());
    const float bottom = origin.y + height;
    if (shared)
    {
        float x = left;
        for (const auto& stats : frames)
        {
            float y = bottom;
            if (stats.traffic.budget)
                for (std::size_t j = 0; j < traffic_names.size(); ++j)
                {
                    const auto amount = sent_bytes(stats, j);
                    if (!amount)
                        continue;
                    const float h = height * static_cast<float>(amount) / static_cast<float>(stats.traffic.budget);
                    draw->AddRectFilled({x, y - h}, {x + step, y}, ImGui::GetColorU32(traffic_colors[j]));
                    y -= h;
                }
            x += step;
        }
    }
    else if (peak)
        for (std::size_t i = 0; i < frames.size(); ++i)
        {
            if (!frames[i].requested_bytes)
                continue;
            const float x = left + step * static_cast<float>(i);
            const float bar = height * static_cast<float>(frames[i].requested_bytes) / static_cast<float>(peak);
            draw->AddRectFilled({x, bottom - std::max(bar, 1.0F)}, {x + step, bottom}, IM_COL32(229, 163, 72, 255));
        }
    if (ImGui::IsItemHovered())
    {
        const auto x = ImGui::GetMousePos().x;
        if (x < left)
            ImGui::SetTooltip("%s over the last %zu rendered frames. Newest on the right.",
                              shared ? "Share of link used" : "Requested bytes", count);
        else
        {
            const auto i = std::min(static_cast<std::size_t>((x - left) / step), frames.size() - 1);
            const auto& sample = frames[i];
            draw->AddLine({x, origin.y}, {x, bottom}, IM_COL32_WHITE);
            ImGui::BeginTooltip();
            ImGui::Text("%zu frames ago   %llu B requested", frames.size() - 1 - i,
                        static_cast<unsigned long long>(sample.requested_bytes));
            if (streaming)
                ImGui::Text("%llu B loaded   %u coarse pixels   %u flat pixels",
                            static_cast<unsigned long long>(sample.transferred_bytes),
                            sample.coarse_pixels, sample.flat_pixels);
            ImGui::Text("%u hits   %u misses   %u downgraded   %u evicted   %u too large",
                        sample.hits, sample.misses, sample.downgrades, sample.evictions, sample.bypasses);
            if (shared)
            {
                ImGui::Separator();
                for (std::size_t j = 0; j < traffic_names.size(); ++j)
                    ImGui::TextColored(traffic_colors[j], "%-12s %7llu B", traffic_names[j],
                                       static_cast<unsigned long long>(sent_bytes(sample, j)));
                ImGui::Text("BSP budget %llu of %llu B", static_cast<unsigned long long>(sample.traffic.available),
                            static_cast<unsigned long long>(sample.traffic.budget));
            }
            ImGui::EndTooltip();
        }
    }
}

ImVec2 preview_size(const FrameTextureRow& row, ImVec2 framebuffer_scale)
{
    return {row.width / framebuffer_scale.x, row.height / framebuffer_scale.y};
}

void draw_preview(SDL_Renderer* renderer, FrameTextureRow& row, ImVec2 size)
{
    ImGui::Dummy(size);
    if (!ImGui::IsItemVisible())
        return;
    if (!row.image)
    {
        row.image.reset(SDL_CreateTexture(renderer, SDL_PIXELFORMAT_RGBA32, SDL_TEXTUREACCESS_STATIC,
                                          static_cast<int>(row.width), static_cast<int>(row.height)));
        if (!row.image || !SDL_SetTextureScaleMode(row.image.get(), SDL_SCALEMODE_NEAREST) ||
            !SDL_UpdateTexture(row.image.get(), nullptr, row.preview.data(), static_cast<int>(row.width * sizeof(ImU32))))
            fail(std::string("cannot upload BSP texture preview: ") + SDL_GetError());
    }
    ImGui::GetWindowDrawList()->AddImage(reinterpret_cast<ImTextureID>(row.image.get()),
                                         ImGui::GetItemRectMin(), ImGui::GetItemRectMax());
}

void draw_row(SDL_Renderer* renderer, const FrameTextureKey& key, FrameTextureRow& row,
              std::uint64_t capacity, bool streaming)
{
    ImGui::TableNextRow();
    ImGui::TableSetColumnIndex(0);
    if (key.catalog)
        ImGui::Text("%u/%zu", key.catalog, key.id);
    else
        ImGui::Text("%zu", key.id);
    ImGui::TableSetColumnIndex(2);
    ImGui::Text("%u", key.mip);
    ImGui::TableSetColumnIndex(3);
    ImGui::Text("%ux%u", row.width, row.height);
    ImGui::TableSetColumnIndex(4);
    ImGui::Text("%5llu", static_cast<unsigned long long>(row.bytes()));
    ImGui::TableSetColumnIndex(5);
    constexpr const char* levels[] = {"M0", "M1", "M2", "M3"};
    const char* result = !row.pixels ? (row.preview_pixels ? "Prev" : "Idle") : row.hit ? "Hit" : !streaming ? "Miss" :
                         row.displayed_mip < 0 ? "Flat" : levels[row.displayed_mip];
    ImGui::TextColored(!row.pixels ? blue : row.hit ? mint : amber, "%s", result);
    ImGui::SetItemTooltip("%s", row.preview_pixels ? "Currently drawn as a preview for finer mips" :
                                !row.pixels ? "Retained from a previous frame" :
                                row.hit ? "Resident at the start of this frame" : !streaming ? "Requested this frame" :
                                row.displayed_mip < 0 ? "Miss. Drawing flat color" : "Miss. Drawing a coarser mip");
    ImGui::TableSetColumnIndex(6);
    ImGui::TextColored(row.resident() ? mint : ImGui::GetStyleColorVec4(ImGuiCol_TextDisabled),
                       "%s", row.resident() ? "Yes" : streaming && row.queued ? "Queued" : "No");
    ImGui::SetItemTooltip("%s", row.resident() ? "Resident after this frame's requests" :
                                row.bytes() > capacity ? "Too large to store" : !streaming ? "Evicted this frame" :
                                row.queued ? "Pending MSU transfer" : "Outside this frame's RAM budget");
    const auto row_end = ImGui::GetWindowDrawList()->GetClipRectMax();

    ImGui::TableSetColumnIndex(1);
    const auto size = preview_size(row, ImGui::GetIO().DisplayFramebufferScale);
    const bool inline_name = size.x + 5 + ImGui::CalcTextSize(row.name.c_str()).x <= ImGui::GetContentRegionAvail().x;
    bool hovered = false;
    if (inline_name)
    {
        draw_preview(renderer, row, size);
        hovered = ImGui::IsItemHovered();
        ImGui::SameLine(0, 5);
    }
    const bool recent = row.pixels && ImGui::GetTime() - row.first_seen < 0.75;
    if (recent)
        ImGui::PushStyleColor(ImGuiCol_Text, IM_COL32(106, 231, 173, 255));
    ImGui::TextUnformatted(row.name.c_str());
    if (recent)
        ImGui::PopStyleColor();
    hovered |= ImGui::IsItemHovered();
    if (!inline_name)
    {
        // Let wide mips span the row below the text, still clipped to
        // the scroll area and the frozen header.
        ImGui::PushClipRect(ImGui::GetWindowDrawList()->GetClipRectMin(), row_end, false);
        draw_preview(renderer, row, size);
        hovered |= ImGui::IsItemHovered();
        ImGui::PopClipRect();
    }
    if (hovered)
    {
        ImGui::BeginTooltip();
        ImGui::Text("%s   Mip %u", row.name.c_str(), key.mip);
        draw_preview(renderer, row, size);
        ImGui::Text("%u x %u   %u BSP pixels   %s", row.width, row.height, row.pixels, result);
        ImGui::TextUnformatted(row.resident() ? "Resident after this frame" : "Outside cache after this frame");
        ImGui::EndTooltip();
    }
}
} // namespace

void FrameTexturePanel::draw_traffic(ReferenceControlLayout* layout)
{
    if (layout)
        layout->begin_row("traffic");
    ImGui::Checkbox("ROM traffic", &next_shared_);
    if (layout)
        layout->add_item("cacheTraffic");
    ImGui::SetItemTooltip("Share the link with gameplay reads. BSP mips keep their configured minimum.\n"
                          "Changing this setting restarts both simulations.");
    if (!shared_)
        return;
    const auto& stats = cache_.stats;
    const auto& link = stats.traffic;
    ImGui::SameLine();
    ImGui::TextColored(mint, "BSP budget %llu / %llu B  %.1f KiB/s",
                       static_cast<unsigned long long>(link.available), static_cast<unsigned long long>(link.budget),
                       link.rate(link.available));
    ImGui::SetItemTooltip("Available this frame before BSP seek delays. %llu B of gameplay reads pending.\n"
                          "The rate is usable payload after verification. PCM playback is separate.",
                          static_cast<unsigned long long>(link.pending()));
    std::array<std::uint64_t, traffic_names.size()> total{};
    std::uint64_t available = 0, dropped = 0;
    double seconds = 0;
    for (auto i = history_count_; i && seconds < 1; --i)
    {
        const auto& sample = history_[i - 1];
        seconds += sample.traffic.seconds;
        available += sample.traffic.available;
        dropped += sample.traffic.dropped();
        for (std::size_t j = 0; j < total.size(); ++j)
            total[j] += sent_bytes(sample, j);
    }
    if (layout)
        layout->begin_row("cadence");
    ImGui::SetNextItemWidth(124);
    ImGui::SliderInt("##romRate", &draws_per_second_, 0, 60,
                     draws_per_second_ ? "%d ROM draws/s" : "Every frame", ImGuiSliderFlags_AlwaysClamp);
    if (layout)
        layout->add_item("cacheRomRate");
    ImGui::SetItemTooltip("Estimate scene reads at this many draws per simulated second, capped at the desktop rate.\n"
                          "Zero samples every rendered frame. Effects follow gameplay events at all rates.");
    ImGui::SameLine();
    ImGui::TextDisabled("Queued %llu B  BSP avg %.1f KiB/s",
                        static_cast<unsigned long long>(link.pending()),
                        seconds ? static_cast<double>(available) / (seconds * 1024) : 0);
    ImGui::SetItemTooltip("Gameplay bytes still queued and the average bandwidth left for BSP mips over the last second.");
    if (layout)
        layout->begin_row("reserve");
    ImGui::SetNextItemWidth(124);
    ImGui::SliderInt("##bspReserve", &bsp_reserve_percent_, 0, 100, "BSP min %d%%", ImGuiSliderFlags_AlwaysClamp);
    if (layout)
        layout->add_item("cacheBspReserve");
    ImGui::SetItemTooltip("Minimum share of the link for queued BSP loads, including seek time.\n"
                          "Either side can use spare bandwidth. Zero gives gameplay full priority.\n"
                          "%llu B reserved this frame, %llu B returned to gameplay.",
                          static_cast<unsigned long long>(link.reserved), static_cast<unsigned long long>(link.returned));
    ImGui::SameLine();
    ImGui::TextColored(mint, "%.2f KiB/s", link_.kib_per_second * bsp_reserve_percent_ / 100.0);
    ImGui::SameLine();
    ImGui::TextDisabled("Dropped %llu B / 1s", static_cast<unsigned long long>(dropped));
    ImGui::SetItemTooltip("Unsent gameplay bytes cancelled over the last second. %llu B dropped this frame.\n"
                          "A new scene replaces obsolete reads. Matching requests keep their progress.",
                          static_cast<unsigned long long>(link.dropped()));
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, {ImGui::GetStyle().ItemSpacing.x, 1});
    ImGui::TextDisabled("%-13s %8s %8s %8s %8s", link.linked ? "Cart est." : "Legacy est.",
                        "Ask B", "Sent B", "KiB/s", "Avg 1s");
    ImGui::SetItemTooltip("New gameplay reads queue for the next interval. Sent includes earlier requests.\n"
                          "Rates use simulated time. Average covers up to the last second of frames.\n%s",
                          link.linked ? "Using exported cartridge sizes and residency." :
                                        "Old export lacks cartridge layout. World reads may be overestimated.");
    for (std::size_t j = 0; j < total.size(); ++j)
    {
        const auto* c = j < msu_channels ? &link.channels[j] : nullptr;
        const auto sent = sent_bytes(stats, j);
        ImGui::TextColored(traffic_colors[j], "%-13s %8llu %8llu %8.1f %8.1f", traffic_names[j],
                           static_cast<unsigned long long>(c ? c->requested : stats.requested_bytes),
                           static_cast<unsigned long long>(sent), link.rate(sent),
                           seconds ? static_cast<double>(total[j]) / (seconds * 1024) : 0);
        if (c)
            ImGui::SetItemTooltip("%u new reads, %llu B queued, %llu B dropped this frame.", c->reads,
                                  static_cast<unsigned long long>(c->pending),
                                  static_cast<unsigned long long>(c->dropped));
        else
            ImGui::SetItemTooltip("Ask counts visible missing mips every frame. Sent includes intermediate previews.");
    }
    ImGui::PopStyleVar();
}

void FrameTexturePanel::draw_cache_controls(ReferenceControlLayout* layout)
{
    const auto record = [layout](std::string_view name) {
        if (layout)
            layout->add_item(name);
    };
    if (layout)
        layout->begin_row("capacity");
    ImGui::TextUnformatted("LRU cache");
    ImGui::SetItemTooltip("One lookup per distinct BSP mip. Hits are counted before loading misses.\n"
                          "The least recently used images leave first. Oversized requests bypass the cache.");
    ImGui::SameLine();
    int kib = capacity_kib_;
    if (ImGui::Button("-"))
        --kib;
    record("cacheDecrease");
    ImGui::SameLine();
    ImGui::SetNextItemWidth(std::clamp(ImGui::GetContentRegionAvail().x - 90, 64.0F, 216.0F));
    ImGui::SliderInt("##capacity", &kib, 0, 256, "%d KiB", ImGuiSliderFlags_AlwaysClamp);
    record("cacheCapacity");
    ImGui::SetItemTooltip("Drag or Ctrl+click to type KiB. Changing capacity restarts with a cold cache.");
    ImGui::SameLine();
    if (ImGui::Button("+"))
        ++kib;
    record("cacheIncrease");
    ImGui::SameLine();
    const bool reset = ImGui::Button("Reset");
    record("cacheReset");
    ImGui::SetItemTooltip("Empty the cache and replay this frame once, even while paused.");
    kib = std::clamp(kib, 0, 256);
    next_capacity_kib_ = kib;
    next_streaming_ = link_.enabled;
    next_shared_ = shared_;
    draw_link_controls(layout);
    if (link_.enabled && !map_.empty())
        draw_traffic(layout);
    if (next_streaming_ != link_.enabled || next_shared_ != shared_ ||
        (link_.enabled && (reset || kib != capacity_kib_)))
        reset_pending_ = true;
    else if (reset || kib != capacity_kib_)
    {
        capacity_kib_ = kib;
        cache_.replay_cold(capacity());
        history_count_ = 0;
        remember_frame();
    }

    char usage[96];
    std::snprintf(usage, sizeof(usage), "%llu / %llu B resident   |   %zu image%s",
                  static_cast<unsigned long long>(cache_.used_bytes), static_cast<unsigned long long>(capacity()),
                  cache_.resident_count, cache_.resident_count == 1 ? "" : "s");
    const float fraction = capacity() ? static_cast<float>(cache_.used_bytes) / static_cast<float>(capacity()) : 0;
    ImGui::PushStyleColor(ImGuiCol_PlotHistogram, IM_COL32(33, 113, 109, 255));
    ImGui::ProgressBar(fraction, {-1, 0}, usage);
    ImGui::PopStyleColor();
    const auto& stats = cache_.stats;
    ImGui::TextColored(mint, "Hits %u", stats.hits);
    ImGui::SameLine(92);
    ImGui::TextColored(amber, "Misses %u", stats.misses);
    ImGui::SameLine(190);
    ImGui::Text("Requested %llu B", static_cast<unsigned long long>(stats.requested_bytes));
    ImGui::SetItemTooltip("Sum of missed image sizes this frame. %u mip reductions, %u evicted, %u too large to store.",
                          stats.downgrades, stats.evictions, stats.bypasses);
    if (ImGui::GetWindowHeight() >= 360)
        draw_history(std::span(history_).first(history_count_), link_.enabled, traffic() != nullptr);

    if (layout)
        layout->begin_row("inventory");
    if (ImGui::RadioButton("Frame", !show_resident_))
        show_resident_ = false;
    record("cacheFrame");
    ImGui::SameLine();
    if (ImGui::RadioButton("Resident", show_resident_))
        show_resident_ = true;
    record("cacheResident");
    ImGui::SetItemTooltip("Includes idle mips retained from earlier frames.");
    ImGui::SameLine();
    ImGui::TextDisabled("  1:1  |  Green name = new");
}

void FrameTexturePanel::draw(SDL_Renderer* renderer, int client_width, int height, bool inspect_controls)
{
    if (!open)
    {
        clear();
        return;
    }
    if (height <= 0)
        return;
    const auto left = view_width(client_width);
    ImGui::SetNextWindowPos({static_cast<float>(left), 0});
    ImGui::SetNextWindowSize({static_cast<float>(client_width - left), static_cast<float>(height)});
    ImGui::Begin("BSP textures", nullptr, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove |
                                              ImGuiWindowFlags_NoSavedSettings);
    const auto frame_count = cache_.stats.hits + cache_.stats.misses;
    ImGui::TextColored(blue, "BSP  %zu textures / %u mips   %llu B (%.2f KiB)", cache_.texture_count, frame_count,
                       static_cast<unsigned long long>(cache_.frame_bytes), cache_.frame_bytes / 1024.0);
    ImGui::SetItemTooltip("Frame total before sprites and HUD. One byte per indexed texel, including cache hits.");
    std::optional<ReferenceControlLayout> layout;
    if (inspect_controls)
        layout.emplace(ImVec2{0, 0});
    draw_cache_controls(layout ? &*layout : nullptr);
    if (layout)
        controls_ = layout->finish(client_width, height);
    const auto visible = [&](const auto& row) { return show_resident_ ? row.resident() : row.pixels != 0; };
    float table_width = 370;
    for (const auto& [key, row] : cache_.rows)
        if (visible(row))
            table_width = std::max(table_width, 48 + preview_size(row, ImGui::GetIO().DisplayFramebufferScale).x);
    if (show_resident_ ? !cache_.resident_count : !frame_count)
        ImGui::TextDisabled("%s", show_resident_ ? "No resident images" : "No BSP textures in this frame");
    else if (ImGui::BeginTable(show_resident_ ? "Residents" : "Levels", 7,
                               ImGuiTableFlags_RowBg | ImGuiTableFlags_BordersInnerV |
                                   ImGuiTableFlags_ScrollY | ImGuiTableFlags_ScrollX,
                               {0, 0}, table_width))
    {
        ImGui::TableSetupScrollFreeze(0, 1);
        ImGui::TableSetupColumn("ID", ImGuiTableColumnFlags_WidthFixed, 28);
        ImGui::TableSetupColumn("Texture", ImGuiTableColumnFlags_WidthStretch);
        ImGui::TableSetupColumn("Mip", ImGuiTableColumnFlags_WidthFixed, 24);
        ImGui::TableSetupColumn("Size", ImGuiTableColumnFlags_WidthFixed, 50);
        ImGui::TableSetupColumn("Bytes", ImGuiTableColumnFlags_WidthFixed, 38);
        ImGui::TableSetupColumn(link_.enabled ? "Draw" : "Use", ImGuiTableColumnFlags_WidthFixed, 30);
        ImGui::TableSetupColumn("Cached", ImGuiTableColumnFlags_WidthFixed, 44);
        ImGui::TableHeadersRow();
        for (auto& [key, row] : cache_.rows)
            if (visible(row))
                draw_row(renderer, key, row, capacity(), link_.enabled);
        ImGui::EndTable();
    }
    ImGui::End();
}

namespace {
// An intact mip in the inventory can still be clipped to the name column.
// Exercise the real table and SDL backend without a window or game assets.
void test_wide_preview()
{
    constexpr int width = 768, height = 320;
    constexpr ImU32 marker = IM_COL32(241, 53, 227, 255);
    std::vector<ImU32> pixels(width * height);
    std::unique_ptr<SDL_Surface, decltype(&SDL_DestroySurface)> surface(
        SDL_CreateSurfaceFrom(width, height, SDL_PIXELFORMAT_RGBA32, pixels.data(), width * sizeof(ImU32)),
        SDL_DestroySurface);
    if (!surface)
        fail(SDL_GetError());
    std::unique_ptr<SDL_Renderer, decltype(&SDL_DestroyRenderer)> renderer(
        SDL_CreateSoftwareRenderer(surface.get()), SDL_DestroyRenderer);
    if (!renderer)
        fail(SDL_GetError());
    std::unique_ptr<ImGuiContext, decltype(&ImGui::DestroyContext)> context(
        ImGui::CreateContext(), ImGui::DestroyContext);
    ImGui::GetIO().IniFilename = nullptr;
    ImGui::GetIO().DisplaySize = {width, height};
    if (!ImGui_ImplSDLRenderer3_Init(renderer.get()))
        fail("cannot initialize frame texture test backend");
    ImGui_ImplSDLRenderer3_NewFrame();
    ImGui::NewFrame();
    FrameTextureList list;
    auto& row = list.rows[{0, 1, 0}];
    row.name = "wide";
    row.width = 256;
    row.height = 8;
    row.pixels = 1;
    list.texture_count = 1;
    list.total_bytes = row.bytes();
    row.preview.assign(row.bytes(), marker);
    FrameTexturePanel panel;
    panel.open = true;
    panel.update(std::move(list));
    panel.draw(renderer.get(), width, height);
    ImGui::Render();
    ImGui_ImplSDLRenderer3_RenderDrawData(ImGui::GetDrawData(), renderer.get());
    SDL_RenderPresent(renderer.get());
    ImGui_ImplSDLRenderer3_Shutdown();
    if (std::ranges::count(pixels, marker) != 256 * 8)
        fail("wide frame texture preview clipped or scaled");
}
} // namespace

void test_frame_textures()
{
    test_frame_texture_cache();
    test_frame_texture_stream();
    test_msu_traffic();
    test_wide_preview();
    MipTexture texture{"wall", 16, 8, std::vector<std::uint8_t>(128, 9), true};
    auto levels = std::make_shared<MipTexture::LowerLevels>();
    levels->at(0).assign(32, 13);
    levels->at(0).back() = 9;
    levels->at(2) = {9, 13};
    texture.lower_levels = std::move(levels);
    std::array<Rgb, 256> palette{};
    palette[13] = {23, 41, 52};
    palette[9] = {75, 63, 130};
    {
        FrameTextureCapture capture(palette);
        capture.record(0, 8, texture, 0);
        capture.record(1, 8, texture, 2); // Absent, falls back to level zero.
        capture.record(2, 8, texture, 1);
        capture.record(3, 5, texture, 1);
        capture.record(3, 9, texture, 0); // Last owner evicts the hidden level.
        const auto images = capture.finish();
        if (images.total_bytes != 288 || images.texture_count != 2 || images.rows.size() != 3 ||
            images.rows.at({0, 8, 0}).pixels != 2 || FrameTextureCapture::active ||
            images.rows.at({0, 8, 1}).preview[0] != IM_COL32(23, 41, 52, 255) || !images.rows.contains({0, 9, 0}))
            fail("frame texture ownership, fallback or mip count mismatch");
        const auto& mip = images.rows.at({0, 8, 1});
        const auto size = preview_size(mip, {1, 1});
        if (size.x != 8 || size.y != 4 || mip.preview.size() != 32 ||
            mip.preview.back() != IM_COL32(75, 63, 130, 255))
            fail("frame texture preview lost native dimensions or edge texels");
    }
    {
        FrameTextureCapture capture(palette);
        capture.record(0, 2, texture, 3);
        const auto images = capture.finish();
        const auto& mip = images.rows.at({0, 2, 3});
        const auto size = preview_size(mip, {2, 2});
        if (size.x != 1 || size.y != 0.5F ||
            mip.preview != std::vector<ImU32>{IM_COL32(75, 63, 130, 255), IM_COL32(23, 41, 52, 255)})
            fail("frame texture preview rescaled a small mip on a high-density display");
    }
    if (FrameTextureCapture::active)
        fail("frame texture capture leaked across frames");
    for (const auto scale : {RenderScale::X2, RenderScale::X3})
    {
        FrameTextureCapture capture(palette);
        const RenderViewportScope viewport(scale, 64, ViewportLayout::IntermissionTail);
        const int first = render_height() - intermission_shift(scale);
        capture.record(logical_pixel_index(0, first - 1), 2, texture, 1);
        capture.record(logical_pixel_index(0, first), 3, texture, 0);
        if (capture.finish().total_bytes != 128)
            fail("frame textures counted overlapping intermission rows");
    }
}

} // namespace quake_bsp_reference
