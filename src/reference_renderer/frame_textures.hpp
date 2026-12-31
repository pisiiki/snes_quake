#pragma once

#include "world.hpp"
#include "msu_traffic.hpp"

namespace quake_bsp_reference {

class FrameTextureCache;
struct ExactTextureSample;

// The world and inline brushes share a directory. External source BSPs
// have their own directories, numbered from one.
struct FrameTextureKey
{
    unsigned catalog{};
    std::size_t id{};
    unsigned mip{};

    auto operator<=>(const FrameTextureKey&) const = default;
};

struct FrameTextureRow
{
    using Palette = std::array<ImU32, kQuakePaletteColors>;
    std::string name;
    unsigned width{};
    unsigned height{};
    unsigned pixels{};
    double first_seen{};
    std::vector<ImU32> preview;
    // The host keeps the original Quake mip chain for modelling an in-place
    // reduction. Only the current indexed raster consumes simulated RAM.
    std::shared_ptr<const MipTexture::LowerLevels> levels;
    std::shared_ptr<const Palette> palette;
    std::unique_ptr<SDL_Texture, decltype(&SDL_DestroyTexture)> image{nullptr, SDL_DestroyTexture};

    // The panel retains idle images with zero pixels. A hit is determined
    // before any fills, while residency describes the end of the frame.
    bool hit{};
    bool target{};
    std::uint64_t keep_bytes{}; // Protected quality of a visible animation frame.
    bool queued{};
    unsigned mip_gap{}; // Largest visible shortfall immediately before this queued step.
    unsigned coverage{}, preview_pixels{};
    int displayed_mip{}; // -1 means flat albedo
    std::uint8_t flat_color{};
    std::uint64_t last_use{};
    bool resident() const { return last_use != 0; }
    std::uint64_t bytes() const { return std::uint64_t{width} * height; }
    void make_preview(std::span<const std::uint8_t> indices);
    unsigned next_mip(unsigned current) const;
};

struct FrameTextureList
{
    std::map<FrameTextureKey, FrameTextureRow> rows;
    std::size_t texture_count{};
    std::uint64_t total_bytes{};
};

// Like RenderViewportScope, one capture brackets synchronous rendering on
// this thread. Track only the winning BSP owner, before sprite composition.
class FrameTextureCapture
{
  public:
    inline static thread_local FrameTextureCapture* active{};

    explicit FrameTextureCapture(const std::array<Rgb, kQuakePaletteColors>& palette,
                                 const FrameTextureCache* stream = nullptr);
    ~FrameTextureCapture();
    FrameTextureCapture(const FrameTextureCapture&) = delete;
    FrameTextureCapture& operator=(const FrameTextureCapture&) = delete;

    const FrameTextureRow* record(std::size_t pixel, std::size_t id, const MipTexture& texture, unsigned mip,
                                  unsigned catalog = 0);
    int source(std::size_t pixel, const MipTexture& texture, unsigned mip, ExactTextureSample& sample,
               double surface_time, unsigned catalog = 0);
    FrameTextureList finish();

  private:
    bool resident(FrameTextureKey key, const MipTexture& texture) const;
    FrameTextureCapture* previous_{};
    const FrameTextureCache* stream_{};
    std::shared_ptr<FrameTextureRow::Palette> palette_;
    FrameTextureList list_;
    decltype(list_.rows)::iterator image(FrameTextureKey key, const MipTexture& texture);
    decltype(list_.rows)::iterator last_{list_.rows.end()};
    std::vector<FrameTextureRow*> owners_;
};

struct TextureCacheStats
{
    static constexpr std::size_t history_length = 120;
    unsigned hits{}, misses{}, evictions{}, downgrades{}, bypasses{};
    std::uint64_t requested_bytes{};
    std::uint64_t transferred_bytes{};
    unsigned coarse_pixels{}, flat_pixels{};
    MsuFrame traffic{};
};

struct TextureLink
{
    bool enabled{};
    int kib_per_second{110};
    int latency_ms{2};
};

struct TextureTransfer
{
    // At most the first queued image has an in-flight RAM reservation.
    std::vector<FrameTextureKey> queue;
    std::uint64_t reserved{};
    double setup_seconds{}, payload_bytes{};
    unsigned completed{}, evictions{}, downgrades{};
    std::uint64_t delivered{};
};

// Fully associative, indexed texel bytes only. Rows are the union of
// the current frame and retained mips, sharing their native SDL previews.
class FrameTextureCache
{
  public:
    std::map<FrameTextureKey, FrameTextureRow> rows;
    std::size_t texture_count{}, resident_count{};
    std::uint64_t frame_bytes{}, used_bytes{};
    TextureCacheStats stats;

    TextureTransfer transfer;
    double advance(double seconds, std::uint64_t capacity, const TextureLink& link);
    void update(FrameTextureList frame, std::uint64_t capacity, double now, bool streaming = false);
    void replay_cold(std::uint64_t capacity);

  private:
    std::uint64_t sequence_{};
    std::optional<std::uint64_t> instant_capacity_;
    std::map<std::pair<unsigned, std::string>, unsigned> observed_frames_;
    void simulate(std::uint64_t capacity, bool streaming = false, bool settled = false);
    void trim(std::uint64_t limit, const FrameTextureKey* incoming = nullptr);
    bool transfer_needed(FrameTextureKey key) const;
    void schedule(std::uint64_t capacity);
};

void test_frame_texture_cache();
void test_frame_texture_stream();

class FrameTexturePanel
{
  public:
    bool open{};
    bool apply(const struct ReferenceTextureControls& update, bool& mipmaps);
    Json settings(bool mipmaps) const;
    int view_width(int client_width) const;
    bool needs_redraw() const { return reset_pending_; }
    void elapse(double seconds);
    const FrameTextureCache* prepare(std::string_view map = {}, std::optional<std::uint16_t> tick = {});
    MsuTraffic* traffic() { return open && link_.enabled && shared_ && !map_.empty() ? &traffic_ : nullptr; }
    void update(FrameTextureList list, std::string_view map = {});
    void draw(SDL_Renderer* renderer, int client_width, int height, bool inspect_controls = false);
    void clear();
    Json inspection() const;

  private:
    FrameTextureCache cache_;
    std::uint64_t applied_command_{};
    TextureLink link_;
    MsuTraffic traffic_;
    int draws_per_second_{5};
    int bsp_reserve_percent_{25};
    bool shared_{true}, next_shared_{true};
    bool reset_pending_{};
    int next_capacity_kib_{32};
    bool next_streaming_{};
    double elapsed_{};
    std::optional<std::uint16_t> last_tick_;
    std::string map_;
    int capacity_kib_{32};
    bool show_resident_{};
    std::array<TextureCacheStats, TextureCacheStats::history_length> history_{};
    std::size_t history_count_{};

    std::uint64_t capacity() const { return static_cast<std::uint64_t>(capacity_kib_) * 1024; }
    void remember_frame();
    Json controls_;
    void draw_cache_controls(class ReferenceControlLayout* layout);
    void draw_link_controls(ReferenceControlLayout* layout);
    void draw_traffic(ReferenceControlLayout* layout);
    Json transfer_inspection() const;
};

void test_frame_textures();

} // namespace quake_bsp_reference
