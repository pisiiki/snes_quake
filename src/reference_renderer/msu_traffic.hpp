#pragma once

#include "world.hpp"

#include <deque>

namespace quake_bsp_reference {

struct AliasSprite;
struct GameplayRenderSnapshot;
struct PackedTextureRaster;

// Archive payload lengths after byte/complement verification. The configured
// link rate is also a payload rate, so checks must not be charged twice.
struct MsuLayout
{
    bool linked{};
    std::vector<unsigned> visibility, coordinates, lightmaps, sprite_rom, sprite_offsets, effects;
    std::vector<std::array<int, 2>> contact_planes;
    bool contact(const GameplayRenderSnapshot& snapshot) const;
    void load(const Json& billboards, const SourceWorld& world, std::string_view map);
};

enum class MsuChannel : unsigned { Visibility, Coordinates, Lightmaps, Sprites, Effects, Count };
inline constexpr std::size_t msu_channels = static_cast<std::size_t>(MsuChannel::Count);

struct MsuCounter
{
    std::uint64_t requested{}, transferred{}, pending{}, dropped{};
    unsigned reads{};
};

struct MsuFrame
{
    std::array<MsuCounter, msu_channels> channels{};
    double seconds{};
    std::uint64_t budget{}, available{}, reserved{}, returned{};
    bool linked{}, sampled{};
    std::uint64_t pending() const;
    std::uint64_t dropped() const;
    double rate(std::uint64_t bytes) const { return seconds > 0 ? static_cast<double>(bytes) / (1024.0 * seconds) : 0; }
    Json inspection(std::uint64_t bsp) const;
};

class MsuTraffic
{
  public:
    MsuFrame frame;
    double advance(double seconds, int kib_per_second, int draws_per_second = 0, unsigned reserve_percent = 0);
    void return_unused(double seconds, int kib_per_second, std::uint64_t bsp_delivered);
    void world(const MsuLayout& layout, const GameplayRenderSnapshot& snapshot, const SourceWorld& world,
               const PackedTextureRaster& raster, std::size_t leaf, std::span<const std::uint8_t> visibility);
    void sprite(const MsuLayout& layout, const AliasSprite& sprite);
    void effect(const MsuLayout& layout, std::string_view name);
    void finish_draw();

  private:
    friend void test_msu_traffic();
    struct Read
    {
        std::size_t key{};
        unsigned bytes{}, remaining{};
        std::uint64_t last_draw{};
    };
    std::array<std::deque<Read>, msu_channels> queues_;
    std::uint64_t draw_{};
    unsigned reserve_fraction_{};
    void request(MsuChannel channel, std::size_t key, unsigned bytes, unsigned reads = 1);
    void serve(std::uint64_t allowance);
    bool cached(MsuChannel channel, std::size_t key, unsigned bytes, bool insert);
    struct Fifo
    {
        std::deque<std::pair<std::size_t, unsigned>> rows;
        unsigned used{};
        bool hit(std::size_t key, unsigned bytes, unsigned limit, unsigned slots, unsigned max_item, bool insert);
    };
    std::string map_;
    bool flat_{};
    double fraction_{}, draw_phase_{};
    std::optional<std::size_t> leaf_;
    std::array<unsigned, 512> uv_tags_{};
    std::array<unsigned, 16> uv_next_{};
    Fifo lightmaps_, sprites_, large_sprites_;
    std::array<unsigned, 4> sound_slots_{};
    bool coordinate_hit(unsigned key, unsigned bytes, bool insert);
};

void test_msu_traffic();

} // namespace quake_bsp_reference
