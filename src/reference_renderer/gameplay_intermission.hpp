#pragma once

#include "gameplay.hpp"
#include "viewport.hpp"

namespace quake_bsp_reference {

// The PPU composes these pixels after BG1 mosaic. Read the original-size pictures
// directly, independent of the ROM tile allocation, OAM and transfer order.
template<class Color>
void draw_intermission(std::span<std::uint8_t> screen, std::span<const std::uint8_t> file,
    const std::array<std::uint16_t, 5>& stats, Color color)
{
    if (screen.size() != 256 * kIntermissionHeight * 2 || file.size() != 4 + 24 * (192 + 144 * 3 + 16 * 2 + 24 * 10)
        || std::string_view(reinterpret_cast<const char*>(file.data()), 4) != "QIM3")
        fail("invalid native intermission artwork or surface");
    // Keep the 320x200 WinQuake picture coordinates on the vertical axis.
    constexpr int top = (kIntermissionHeight - 200) / 2;
    const auto draw = [&](int id, int x, int y) {
        const int width = id == 0 ? 192 : id < 4 ? 144 : id < 6 ? 16 : 24;
        const int offset = id == 0 ? 0 : id < 4 ? 192 + 144 * (id - 1) :
            id < 6 ? 624 + 16 * (id - 4) : 656 + 24 * (id - 6);
        auto pixels = file.subspan(4 + 24 * offset, 24 * width);
        for (int j = 0; j < 24; ++j)
            for (int i = 0; i < width; ++i)
            {
                const auto index = pixels[j * width + i];
                if (index == 255)
                    continue;
                const auto word = color(index, true);
                const auto at = 2 * ((top + y + j) * 256 + x + i);
                screen[at] = std::uint8_t(word);
                screen[at + 1] = std::uint8_t(word >> 8);
            }
    };
    const auto number = [&](unsigned value, int y, bool total) {
        const auto text = std::to_string(value % 1000);
        int x = (total ? 248 : 184) - 24 * int(text.size());
        for (const char digit : text)
        {
            draw(6 + digit - '0', x, y);
            x += 24;
        }
    };
    draw(0, 32, 24);
    for (int row = 0; row < 3; ++row)
    {
        const int y = 64 + row * 40;
        draw(1 + row, 0, y);
        draw(row == 0 ? 4 : 5, 184, y);
        if (row)
        {
            number(stats[2 * row - 1], y, false);
            number(stats[2 * row], y, true);
        }
    }
    number(stats[0] / 60, 64, false);
    draw(6 + stats[0] / 10 % 6, 200, 64);
    draw(6 + stats[0] % 10, 224, 64);
}

} // namespace quake_bsp_reference
