#pragma once

#include "world.hpp"

namespace quake_bsp_reference {

class GameplayLeafAudio
{
  public:
    explicit GameplayLeafAudio(std::vector<std::uint8_t> bsp) : bsp_(std::move(bsp))
    {
        if (read_i32(bsp_, 0) != 29)
            fail("unsupported START audio BSP version");
        const auto model = lump(14);
        root_ = read_i32(model, 36);
        origin_ = {(read_f32(model, 0) + read_f32(model, 12)) * 0.5,
                   (read_f32(model, 4) + read_f32(model, 16)) * 0.5,
                   (read_f32(model, 8) + read_f32(model, 20)) * 0.5};
    }

    std::array<std::uint8_t, 2> volumes(const std::array<std::int16_t, 3>& eye_q4) const
    {
        const Vec3 eye = origin_ + Vec3{eye_q4[0] / 16.0, eye_q4[1] / 16.0, eye_q4[2] / 16.0};
        const auto nodes = lump(5);
        const auto planes = lump(1);
        const auto leaves = lump(10);
        auto node = root_;
        for (std::size_t visited = 0; node >= 0; ++visited)
        {
            if (visited >= nodes.size() / 24)
                fail("cyclic START audio BSP");
            const auto offset = static_cast<std::size_t>(node) * 24;
            const auto plane = static_cast<std::size_t>(read_i32(nodes, offset)) * 20;
            const Vec3 normal{read_f32(planes, plane), read_f32(planes, plane + 4), read_f32(planes, plane + 8)};
            const auto distance = dot(eye, normal) - read_f32(planes, plane + 12);
            node = read_i16(nodes, offset + (distance > 0 ? 4 : 6));
        }
        const auto offset = static_cast<std::size_t>(~node) * 28;
        require_range(leaves, offset, 28, "START audio BSP leaf");
        const auto volume = [](std::uint8_t source) -> std::uint8_t {
            const auto gain = source * 3 / 10;
            return gain < 8 ? 0 : static_cast<std::uint8_t>(gain);
        };
        return {volume(leaves[offset + 24]), volume(leaves[offset + 25])};
    }

  private:
    std::span<const std::uint8_t> lump(std::size_t index) const
    {
        const auto offset = static_cast<std::size_t>(read_i32(bsp_, 4 + 8 * index));
        const auto length = static_cast<std::size_t>(read_i32(bsp_, 8 + 8 * index));
        require_range(bsp_, offset, length, "START audio BSP lump");
        return std::span(bsp_).subspan(offset, length);
    }

    std::vector<std::uint8_t> bsp_;
    Vec3 origin_{};
    std::int32_t root_{};
};

} // namespace quake_bsp_reference
