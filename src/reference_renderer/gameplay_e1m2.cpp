#include "gameplay_internal.hpp"

#include <algorithm>
#include <cstdlib>

namespace quake_bsp_reference {
namespace {
bool touches_box(const GamePoint& point, const Json& box)
{
    for (std::size_t axis = 0; axis < point.size(); ++axis)
        if (point[axis] < box.at("eyeMinQ4").at(axis).get<int>() ||
            point[axis] > box.at("eyeMaxQ4").at(axis).get<int>())
            return false;
    return true;
}
} // namespace

void GameplaySession::Impl::e1m3_mover_tick(std::size_t index, const Json& mover, int age)
{
    const int ticks = mover.at("ticksQ6").get<int>();
    const int return_at = mover.contains("returnWaitQ6") ? ticks + mover.at("returnWaitQ6").get<int>() : 0;
    if (return_at && age > return_at)
        age = ticks - (age - return_at);
    age = std::clamp(age, 0, ticks);
    const int start = mover.at("positionsQ4").front().get<int>();
    const int end = mover.at("positionsQ4").back().get<int>();
    const int numerator = (end - start) * age;
    const int next = mover.contains("trajectoryQ4") ? mover.at("trajectoryQ4").at(std::size_t(age)).get<int>()
        : start + (numerator - (numerator < 0 ? ticks - 1 : 0)) / ticks;
    auto& offset = exit_offsets_q4.at(index);
    const int delta = next - offset;
    if (delta && mover.contains("rider") && walk.grounded && gs(player("HEALTH")) > 0)
    {
        const auto& rider = mover.at("rider");
        const auto point = walk.pending ? walk.pending_xyz : camera;
        if (point[0] >= rider.at("eyeMinQ4").at(0).get<int>()
            && point[0] < rider.at("eyeMaxQ4").at(0).get<int>()
            && point[1] >= rider.at("eyeMinQ4").at(1).get<int>()
            && point[1] < rider.at("eyeMaxQ4").at(1).get<int>())
        {
            auto below = point;
            below[2] = gs(point[2] - 5);
            const auto support = trace(point, below);
            const auto plane = (support.plane & 0x1ff8U) |
                (constant("WALK_HULL_EXTENDED_PLANES") ? (support.plane & 2U) << 12 : 0U);
            const auto base = std::size_t(constant("WALK_HULL_PLANES"));
            if (support.hit && (support.plane & 0xe004) == 0xa004
                && game_u16(bytes("QuakeBSPWalkHull.bin"), base + plane) == index + 1)
            {
                auto lifted = point;
                lifted[2] = gs(point[2] + delta);
                if (delta < 0)
                    offset = next;
                const auto obstruction = trace(point, lifted);
                if (obstruction.hit)
                {
                    if (delta < 0)
                        offset -= delta;
                    return;
                }
                walk.from = walk.pending_xyz = lifted;
                walk.pending = true;
            }
        }
    }
    if (delta)
    {
        offset = next;
        walk.support_valid = false;
    }
    if (mover.contains("secondTrajectoryQ4"))
    {
        auto& secondary = exit_offsets_q4.at(std::size_t(constant("QC_EXIT_MOVER_COUNT")) + index);
        const auto position = mover.at("secondTrajectoryQ4").at(std::size_t(age)).get<int>();
        if (secondary != position)
        {
            secondary = position;
            walk.support_valid = false;
        }
    }
    GameWord pose = 0;
    for (const auto& threshold : mover.at("poseThresholds"))
        if (age >= threshold.get<int>())
            ++pose;
    exit_poses.at(index) = pose;
}

bool GameplaySession::Impl::e1m4_platform_blocked(const GamePoint& eye, const Json& mover,
                                                 std::size_t index, int next)
{
    const auto& rider = mover.at("rider");
    if (gs(player("HEALTH")) <= 0 ||
        eye[0] < rider.at("eyeMinQ4").at(0).get<int>() || eye[0] > rider.at("eyeMaxQ4").at(0).get<int>() ||
        eye[1] < rider.at("eyeMinQ4").at(1).get<int>() || eye[1] > rider.at("eyeMaxQ4").at(1).get<int>())
        return false;
    auto& offset = exit_offsets_q4.at(index);
    const int delta = next - offset;
    const bool on_top = walk.grounded && std::abs(eye[2] - offset - rider.at("floorQ4").get<int>()) <= 4;
    auto relative = eye;
    relative[2] = gs(eye[2] - (on_top ? 5 : delta));
    const auto support = trace(eye, relative);
    const auto plane = (support.plane & 0x1ff8U) |
        (constant("WALK_HULL_EXTENDED_PLANES") ? (support.plane & 2U) << 12 : 0U);
    const auto base = std::size_t(constant("WALK_HULL_PLANES"));
    if (!support.hit || (support.plane & 0xe004) != 0xa004 ||
        game_u16(bytes("QuakeBSPWalkHull.bin"), base + plane) != index + 1)
        return false;
    auto pushed = eye;
    pushed[2] = gs(eye[2] + delta);
    const int previous = offset;
    if (delta < 0 && on_top)
        offset = next;
    if (trace(eye, pushed).hit)
    {
        offset = previous;
        return true;
    }
    walk.from = walk.pending_xyz = pushed;
    walk.pending = true;
    return false;
}

void GameplaySession::Impl::e1m4_platforms_tick(const GamePoint& eye, const Json& movers)
{
    const auto first = std::size_t(constant("QC_E1M4_PLATFORM_FIRST"));
    for (std::size_t slot = 0; slot < platform_phase.size(); ++slot)
    {
        const auto index = first + slot;
        const auto& mover = movers.at(index);
        auto& motion = platform_phase[slot];
        auto& age = platform_age[slot];
        auto& wait = platform_wait[slot];
        const bool touched = gs(player("HEALTH")) > 0 && touches_box(eye, mover.at("centerTouch"));
        if (motion == 0)
        {
            if (!touched)
                continue;
            motion = 1;
            age = 0;
        }
        else if (motion == 2)
        {
            if (touched)
                wait = mover.at("occupiedWaitQ6").get<GameWord>();
            if (--wait)
                continue;
            motion = 3;
            age = 0;
            continue;
        }
        const auto duration = mover.at("ticksQ6").get<GameWord>();
        const auto next = mover.at(motion == 1 ? "trajectoryQ4" : "descentQ4").at(age + 1).get<int>();
        auto& offset = exit_offsets_q4[index];
        if (offset != next)
        {
            if (e1m4_platform_blocked(eye, mover, index, next))
            {
                field(512, "HEALTH") = gw(gs(player("HEALTH")) - environmental_damage(1));
                damage_flash = 4;
                motion = motion == 1 ? 3 : 1;
                age = std::min<GameWord>(gw(duration - age), gw(duration - 1));
                continue;
            }
            offset = next;
            walk.support_valid = false;
        }
        ++age;
        const auto elapsed = motion == 1 ? age : duration - age;
        auto& pose = exit_poses[index];
        pose = 0;
        for (const auto& threshold : mover.at("poseThresholds"))
            if (elapsed >= threshold.get<int>())
                ++pose;
        if (age == duration)
        {
            motion = motion == 1 ? 2 : 0;
            if (motion == 2)
                wait = mover.at("platformWaitQ6").get<GameWord>();
        }
    }
}

void GameplaySession::Impl::e1m2_machinery_tick()
{
    const auto& machinery = metadata().at("stockExitMachinery");
    const auto& groups = machinery.at("groups");
    const auto& movers = machinery.at("movers");
    const auto point = walk.pending ? walk.pending_xyz : camera;
    const bool alive = gs(player("HEALTH")) > 0;
    const bool e1m3 = constant("QC_E1M3_GOLD_KEY");
    const auto key_name = e1m3 ? "goldKey" : "silverKey";
    if (alive && !e1m2_key && touches_box(point, machinery.at(key_name).at("trigger")))
        e1m2_key = 1;
    for (std::size_t i = 0; i < groups.size(); ++i)
    {
        const auto& group = groups.at(i);
        const auto bit = GameWord(1U << i);
        const bool permanent = group.at("waitQ6") == -1;
        const bool silver = i == std::size_t(constant("QC_E1M2_SILVER_GROUP"));
        const bool shot = e1m3 && i == std::size_t(constant("QC_E1M3_SHOT_GROUP"));
        auto& age = e1m2_group_age.at(i);
        auto& wait = e1m2_group_wait.at(i);
        const auto duration = group.at("durationQ6").get<GameWord>();
        if (alive && (!permanent || !(exit_targets & bit)) && (!silver || e1m2_key == 1)
            && (shot ? e1m3_stair_button_hit : touches_box(point, group.at("trigger"))))
        {
            exit_targets |= bit;
            if (!permanent)
                wait = group.at("waitQ6").get<GameWord>();
            if (silver)
                e1m2_key = 2;
        }
        if (exit_targets & bit)
        {
            if (age < duration)
                ++age;
            else
            {
                if (!permanent && wait && !--wait)
                    exit_targets &= ~bit;
                if (e1m3)
                    continue;
            }
        }
        else if (age)
            --age;
        else
            continue;
        for (const auto& index : group.at("movers"))
        {
            const auto j = index.get<std::size_t>();
            const auto& mover = movers.at(j);
            auto& pose = exit_poses.at(j);
            const auto elapsed = int(age) - mover.at("delayQ6").get<int>();
            if (e1m3)
            {
                e1m3_mover_tick(j, mover, elapsed);
                continue;
            }
            GameWord next = 0;
            for (const auto& threshold : mover.at("poseThresholds"))
                if (elapsed >= threshold.get<int>())
                    ++next;
            if (pose != next)
            {
                pose = next;
                walk.support_valid = false;
            }
        }
    }
    if (constant("QC_E1M4_LIFTS"))
        e1m4_platforms_tick(point, movers);
    if (e1m3)
    {
        const auto index = std::size_t(constant("QC_E1M3_PLATFORM"));
        const auto& platform = movers.at(index);
        const auto limit = platform.at("ticksQ6").get<unsigned>();
        if (!key_platform_phase && alive &&
            (touches_box(point, platform.at("useTriggers").at(0)) ||
             touches_box(point, platform.at("useTriggers").at(1))))
        {
            key_platform_phase = 1;
            exit_targets |= GameWord(1U << groups.size());
        }
        if (key_platform_phase == 4 && !--key_platform_wait)
            key_platform_phase = 1;
        if (key_platform_phase == 2 && alive && touches_box(point, platform.at("centerTouch")))
            key_platform_phase = 3;
        if (key_platform_phase == 1)
        {
            if (++key_platform_age == limit)
                key_platform_phase = 2;
            e1m3_mover_tick(index, platform, int(key_platform_age));
        }
        else if (key_platform_phase == 3)
        {
            if (!--key_platform_age)
            {
                key_platform_phase = 4;
                key_platform_wait = 3 * 64;
            }
            e1m3_mover_tick(index, platform, int(key_platform_age));
        }
    }
}

} // namespace quake_bsp_reference
