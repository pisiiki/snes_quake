#pragma once

#include "gameplay.hpp"

namespace quake_bsp_reference {

inline std::uint16_t start_torch_frame(const Json& actor, unsigned video_tick)
{
    const auto& ends = actor.at("animationEndTicks");
    const auto& frames = actor.at("animationFrames");
    if (ends.empty() || ends.size() != frames.size())
        throw std::runtime_error("START torch animation has invalid group dimensions");
    const unsigned period = ends.back().get<unsigned>();
    if (!period)
        throw std::runtime_error("START torch animation has an empty interval");
    const unsigned tick = video_tick % period;
    for (std::size_t index = 0; index < ends.size(); ++index)
        if (tick < ends.at(index).get<unsigned>())
            return frames.at(index).get<std::uint16_t>();
    throw std::runtime_error("START torch animation has no covering frame");
}

} // namespace quake_bsp_reference
