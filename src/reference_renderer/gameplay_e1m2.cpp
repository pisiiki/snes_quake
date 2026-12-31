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
                apply_environmental_damage(1);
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

void GameplaySession::Impl::monster_use(GameWord actor, GameWord activator)
{
    if (activator != 512 || field(actor, "ENEMY") || gs(field(actor, "HEALTH")) <= 0 ||
        (player("FLAGS") & 128) || (items_high & 8))
        return;
    field(actor, "ENEMY") = activator;
    field(actor, "NEXTTHINK") = gw(clock + 6);
    field(actor, "THINK") = gw(constant("QC_ALERT_THINK"));
}

void GameplaySession::Impl::dispatch_monster_alerts()
{
    const auto& groups = metadata().at("stockExitMachinery").at("groups");
    const auto found = gw(constant("QC_ALERT_THINK"));
    alert_waiting = false;
    for (std::size_t i = 0; i < groups.size(); ++i)
    {
        const auto& group = groups.at(i);
        if (!group.contains("alertSlots"))
            continue;
        // The BSP's target order can differ from the sprite class order.
        for (const auto& slot : group.at("alertSlots"))
        {
            const auto actor = gw(slot.get<int>() * 512);
            if (alert_uses & (1u << i))
                monster_use(actor, 512);
            if (field(actor, "THINK") != found)
                continue;
            if (clock < field(actor, "NEXTTHINK"))
            {
                alert_waiting = true;
                continue;
            }
            global("SELF") = actor;
            global("OTHER") = 0;
            budget = 4096;
            invoke(found);
        }
    }
    alert_uses = 0;
}

bool GameplaySession::Impl::castle_push(GamePoint& eye, std::size_t index, const Json& mover, const GamePoint& delta)
{
    const auto& box = mover.at("sweep");
    if (gs(player("HEALTH")) <= 0 || !touches_box(eye, box))
        return true;
    const auto axis = mover.at("axis").get<std::size_t>();
    auto& offset = exit_offsets_q4.at(index);
    const auto previous = offset;
    const bool rider = axis == 2 && walk.grounded &&
        std::abs(eye[2] - previous - box.at("floorQ4").get<int>()) <= 4;
    auto relative = eye;
    if (rider)
        relative[2] -= 5;
    else
        for (unsigned i = 0; i < 3; ++i)
            relative[i] = gs(eye[i] - delta[i]);
    const auto support = trace(eye, relative);
    const auto plane = (support.plane & 0x1ff8U) |
        (constant("WALK_HULL_EXTENDED_PLANES") ? (support.plane & 2U) << 12 : 0U);
    const auto base = std::size_t(constant("WALK_HULL_PLANES"));
    if (!support.hit || support.plane < 0x6000 || !(support.plane & 4))
        return true;
    const auto owner = game_u16(bytes("QuakeBSPWalkHull.bin"), base + plane) - 1u;
    const auto extra = mover.value("extraOffset", 0u);
    if (owner != index && !(extra && owner >= extra && owner < extra + mover.at("extraAxes").size()))
        return true;
    auto pushed = eye;
    for (unsigned i = 0; i < 3; ++i)
        pushed[i] = gs(eye[i] + delta[i]);
    if (rider && delta[2] < 0)
        offset += delta[2];
    if (trace(eye, pushed).hit)
    {
        offset = previous;
        const auto damage = mover.at("damage").get<int>();
        if (damage && !castle_crush_wait[index])
        {
            if (extra)
                castle_crush_wait[index] = 32;
            apply_environmental_damage(damage);
        }
        return false;
    }
    walk.from = walk.pending_xyz = eye = pushed;
    walk.pending = true;
    return true;
}

bool GameplaySession::Impl::castle_move(GamePoint& eye, std::size_t index, const Json& mover, int elapsed)
{
    const auto target = std::clamp(elapsed, 0, mover.at("ticksQ6").get<int>());
    auto& age = castle_mover_age.at(index);
    if (age == target)
        return true;
    const auto step = std::size_t(age + (target > age ? 1 : -1));
    const auto axis = mover.at("axis").get<unsigned>();
    const auto extra = mover.value("extraOffset", 0u);
    const auto lanes = extra ? mover.at("extraAxes").size() : 0;
    GamePoint next{}, delta{};
    next[axis] = gs(mover.at("trajectoryQ4").at(step).get<int>());
    delta[axis] = gs(next[axis] - exit_offsets_q4[index]);
    if (extra)
    {
        if (castle_crush_wait[index])
            --castle_crush_wait[index];
        for (std::size_t j = 0; j < lanes; ++j)
        {
            next[j] = gs(mover.at("extraAxes").at(j).at("trajectoryQ4").at(step).get<int>());
            delta[j] = gs(next[j] - exit_offsets_q4.at(extra + j));
        }
    }
    if (delta != GamePoint{})
    {
        if (!castle_push(eye, index, mover, delta))
            return false;
        exit_offsets_q4[index] = next[axis];
        for (std::size_t j = 0; j < lanes; ++j)
            exit_offsets_q4.at(extra + j) = next[j];
        walk.support_valid = false;
    }
    age = gw(step);
    // Select the nearest renderer sample independently of the console's table.
    const auto& positions = mover.at("positionsQ4");
    const auto distance = [&](std::size_t i) {
        auto d = next[axis] - positions[i].get<int>();
        auto squared = d * d;
        for (std::size_t j = 0; j < lanes; ++j)
        {
            d = next[j] - mover.at("extraAxes").at(j).at("positionsQ4").at(i).get<int>();
            squared += d * d;
        }
        return squared;
    };
    std::size_t closest = 0;
    for (std::size_t i = 1; i < positions.size(); ++i)
        if (distance(i) < distance(closest))
            closest = i;
    if (exit_poses[index] != closest)
    {
        exit_poses[index] = gw(closest);
        ++castle_revision;
    }
    return true;
}

void GameplaySession::Impl::castle_trap_tick()
{
    if (spike_reset)
        --spike_reset;
    if (gs(player("HEALTH")) <= 0)
        return;
    const auto& trap = metadata().at("stockExitMachinery").at("spikeTrap");
    const auto eye = walk.pending ? walk.pending_xyz : camera;
    if (skill_active >= 2 && !spike_lamps && touches_box(eye, trap.at("switch")))
        spike_lamps = 1;
    if (spike_reset || !touches_box(eye, trap.at("plate")))
        return;

    spike_reset = trap.at("waitSteps").get<GameWord>();
    ++spike_volleys;
    const auto excluded = 0x100u << std::min(skill_active, 2u);
    for (const auto& shot : trap.at("shooters"))
    {
        if (excluded & shot.at("excludeSkills").get<unsigned>())
            continue;
        const auto free = std::find_if(nails.begin(), nails.end(), [](const auto& nail) { return !nail.life; });
        if (free == nails.end())
            break;
        *free = NailProjectile{};
        free->life = 120;
        free->origin = shot.at("originQ3").get<GamePoint>();
        free->delta = shot.at("deltaQ5").get<GamePoint>();
        free->yaw = gw(shot.at("yaw").get<unsigned>() | (shot.at("superSpike").get<bool>() ? 512 : 256));
        ++sounds;
        auto shooter_origin = free->origin;
        shooter_origin[2] -= 22 * 8; // Remove the projectile coordinate offset.
        play_sound(trap.at("cue").get<std::string>(), shot.at("entity").get<GameWord>(), 2, 255, 64,
                   sound_position_q3(shooter_origin));
    }
}

void GameplaySession::Impl::castle_lift_tick(GamePoint& eye, const Json& machinery)
{
    const auto index = machinery.at("lift").get<std::size_t>();
    const auto& lift = machinery.at("movers").at(index);
    auto& offset = exit_offsets_q4.at(index);
    auto& elapsed = castle_mover_age.at(index);
    const auto change = [&](GameWord phase) {
        lift_phase = phase;
        elapsed = 0;
        ++sounds;
        play_sound(lift.at(phase & 1 ? "moveSound" : "stopSound").get<std::string>(),
                   gw(0xf100 + index), 2);
    };
    if (lift_phase == 0 || lift_phase == 2)
    {
        const bool occupied = gs(player("HEALTH")) > 0 && touches_box(eye, lift.at("centerTouch"));
        if (lift_phase == 2)
        {
            if (occupied)
                lift_wait = lift.at("occupiedWaitQ6").get<GameWord>();
            if (!--lift_wait)
                change(3);
            return;
        }
        if (!occupied)
            return;
        change(1);
    }

    // Keep the unrounded position when a blocked pusher reverses between stops.
    const int bottom = lift.at("trajectoryQ4").front().get<int>();
    const int step = lift.at("speed").get<int>() / 2;
    const int height = std::clamp(lift_height_q5 + (lift_phase == 1 ? step : -step), 0, -2 * bottom);
    const int next = bottom + height / 2 + (height % 4 == 3);
    const int destination = lift_phase == 1 ? 0 : bottom;
    if (!castle_push(eye, index, lift, {0, 0, gs(next - offset)}))
    {
        change(lift_phase == 1 ? 3 : 1);
        return;
    }
    lift_height_q5 = gw(height);
    offset = next;
    ++elapsed;
    walk.support_valid = false;
    const auto& stops = lift.at("positionsQ4");
    const auto nearest = std::min_element(stops.begin(), stops.end(), [&](const Json& a, const Json& b) {
        return std::abs(a.get<int>() - offset) < std::abs(b.get<int>() - offset);
    });
    const auto pose = gw(std::distance(stops.begin(), nearest));
    if (exit_poses[index] != pose)
    {
        exit_poses[index] = pose;
        ++castle_revision;
    }
    if (offset == destination)
    {
        change(lift_phase == 1 ? 2 : 0);
        if (lift_phase == 2)
            lift_wait = lift.at("platformWaitQ6").get<GameWord>();
    }
}

void GameplaySession::Impl::castle_doors_tick(GamePoint& eye, const Json& machinery)
{
    const auto& team = machinery.at("automaticDoor");
    const auto first = team.at("movers").front().get<std::size_t>();
    const bool alive = gs(player("HEALTH")) > 0;
    for (auto& time : castle_door_cooldowns)
        if (time)
            --time;
    const bool touched = alive && !castle_door_cooldowns[0] && touches_box(eye, team.at("trigger"));
    if (touched)
        castle_door_cooldowns[0] = team.at("cooldownQ6").get<GameWord>();
    for (std::size_t leaf = 0; leaf < 2; ++leaf)
    {
        const auto index = first + leaf;
        const auto& mover = machinery.at("movers").at(index);
        auto& motion = castle_door_phase[leaf];
        auto& wait = castle_door_wait[leaf];
        auto& age = castle_mover_age.at(index);
        const auto sound = [&](bool moving) {
            if (!leaf)
            {
                ++sounds;
                play_sound(moving ? "doors/stndr1.wav" : "doors/stndr2.wav", gw(0xf100 + index), 2);
            }
        };
        const auto start = [&](GameWord direction) {
            motion = direction;
            age = 0;
            sound(true);
        };
        if (touched && (motion == 0 || motion == 3))
            start(1);
        if (!motion)
            continue;
        if (motion == 2)
        {
            if (touched)
                wait = team.at("waitQ6").get<GameWord>();
            if (!--wait)
                start(3);
            continue;
        }

        // A reversal starts at the last accepted offset. The clipped final
        // interval belongs at the destination in BOTH directions.
        auto& offset = exit_offsets_q4[index];
        const int stop = motion == 1 ? mover.at("positionsQ4").back().get<int>() : 0;
        const int speed = mover.at("speed").get<int>() / 4;
        const int dy = std::clamp(stop - offset, -speed, speed);
        if (dy && !castle_push(eye, index, mover, {0, gs(dy), 0}))
        {
            start(motion == 1 ? 3 : 1);
            continue;
        }
        offset += dy;
        ++age;
        walk.support_valid = false;
        const auto& poses = mover.at("positionsQ4");
        const auto nearest = std::min_element(poses.begin(), poses.end(), [&](const Json& a, const Json& b) {
            return std::abs(a.get<int>() - offset) < std::abs(b.get<int>() - offset);
        });
        const auto pose = gw(std::distance(poses.begin(), nearest));
        if (exit_poses[index] != pose)
        {
            exit_poses[index] = pose;
            ++castle_revision;
        }
        if (offset == stop)
        {
            motion = motion == 1 ? 2 : 0;
            age = 0;
            if (motion == 2)
                wait = team.at("waitQ6").get<GameWord>();
            sound(false);
        }
    }

    if (!alive || e1m2_key)
        return;
    const auto silver = std::size_t(constant("QC_E1M2_SILVER_GROUP"));
    for (unsigned i = 0; i < 2; ++i)
    {
        const auto& bounds = i ? machinery.at("groups").at(silver).at("trigger") : machinery.at("shortcutTouch");
        if (castle_door_cooldowns[i + 1] || !touches_box(eye, bounds))
            continue;
        castle_door_cooldowns[i + 1] = hub_warning_duration;
        hub_warning_ticks = hub_warning_duration;
        hub_warning_gate = gw(constant("QC_CASTLE_DOOR_GATE") + i);
        ++hub_warning_events;
        ++sounds;
        play_sound(i ? "doors/medtry.wav" : "misc/talk.wav", i ? 0xf106 : 512, 2);
    }
}

void GameplaySession::Impl::e1m2_machinery_tick()
{
    const auto& machinery = metadata().at("stockExitMachinery");
    const auto& groups = machinery.at("groups");
    const auto& movers = machinery.at("movers");
    auto point = walk.pending ? walk.pending_xyz : camera;
    const bool alive = gs(player("HEALTH")) > 0;
    const bool e1m3 = constant("QC_E1M3_GOLD_KEY");
    const bool castle = constant("QC_E1M2_MOTION");
    const auto key_name = e1m3 ? "goldKey" : "silverKey";
    if (alive && !e1m2_key && touches_box(point, machinery.at(key_name).at("trigger")))
    {
        e1m2_key = 1;
        if (castle)
        {
            ++sounds;
            play_sound("misc/medkey.wav", 512, 3);
        }
    }
    if (machinery.contains("automaticDoor"))
        castle_doors_tick(point, machinery);
    if (castle_panel == 1)
    {
        const auto& panel = machinery.at("secretPanel");
        const auto slot = panel.at("slot").get<std::size_t>();
        const auto& mover = movers.at(slot);
        const int time = castle_mover_age.at(slot) + 1;
        if (castle_move(point, slot, mover, time))
        {
            if (time == mover.at("ticksQ6").get<int>())
                castle_panel = 2;
            if (castle_panel == 2 || time == panel.at("firstStopQ6") || time == panel.at("resumeQ6"))
            {
                ++sounds;
                play_sound(time == panel.at("resumeQ6") ? "doors/basesec1.wav" : "doors/basesec2.wav",
                           0xf081, 2);
            }
        }
    }
    if (machinery.contains("lift"))
        castle_lift_tick(point, machinery);
    for (std::size_t i = 0; i < groups.size(); ++i)
    {
        const auto& group = groups.at(i);
        const auto bit = GameWord(1U << i);
        if (group.value("excludeSkills", 0u) & (0x100u << std::min(skill_active, 2u)))
            continue;
        const bool permanent = group.at("waitQ6") == -1;
        const bool silver = i == std::size_t(constant("QC_E1M2_SILVER_GROUP"));
        const bool shot = e1m3 && i == std::size_t(constant("QC_E1M3_SHOT_GROUP"));
        const bool stationary_switch = group.contains("shotModel");
        auto& age = e1m2_group_age.at(i);
        auto& wait = e1m2_group_wait.at(i);
        const auto duration = group.at("durationQ6").get<GameWord>();
        if (stationary_switch && !(exit_targets & bit))
        {
            if (castle_button && ++castle_button > group.at("callbackQ6").get<int>())
            {
                exit_targets |= bit;
                if (group.contains("alertSlots"))
                    alert_uses |= bit;
            }
            continue;
        }
        if (alive && (!permanent || !(exit_targets & bit)) && (!silver || (e1m2_key == 1 && !castle_door_cooldowns[2]))
            && (shot ? e1m3_stair_button_hit : touches_box(point, group.at("trigger"))))
        {
            exit_targets |= bit;
            if (group.contains("alertSlots") && !group.contains("alertDelayQ6"))
                alert_uses |= bit;
            if (!permanent)
                wait = group.at("waitQ6").get<GameWord>();
            if (silver)
                e1m2_key = 2;
            if (castle && silver)
            {
                ++sounds;
                play_sound("doors/meduse.wav", gw(0xf100 + group.at("movers").front().get<int>()), 2);
            }
        }
        if (exit_targets & bit)
        {
            if (age < duration)
                ++age;
            else
            {
                if (!permanent && wait && !--wait)
                    exit_targets &= ~bit;
                if (e1m3 || castle)
                    continue;
            }
        }
        else if (age)
            --age;
        else
            continue;
        const int group_time = age;
        if (group_time == group.value("alertDelayQ6", -1))
            alert_uses |= bit;
        for (const auto& index : group.at("movers"))
        {
            const auto j = index.get<std::size_t>();
            const auto& mover = movers.at(j);
            auto& pose = exit_poses.at(j);
            const auto elapsed = group_time - mover.at("delayQ6").get<int>();
            if (castle)
            {
                const auto before = castle_mover_age.at(j);
                const bool moved = castle_move(point, j, mover, elapsed);
                if (group_time == duration && (!moved || castle_mover_age.at(j) < mover.at("ticksQ6").get<int>()))
                    age = gw(group_time - 1);
                if (before != castle_mover_age.at(j) && mover.contains("audio"))
                {
                    const auto& cue = mover.at("audio");
                    const auto time = castle_mover_age.at(j);
                    const bool first = time == 1 || (time == 125 && mover.contains("extraAxes"));
                    if (first || time == mover.at("ticksQ6").get<int>())
                    {
                        const auto sound = cue.at(first ? "start" : "stop").get<std::string>();
                        if (!sound.empty())
                        {
                            ++sounds;
                            auto origin = cue.at("origin").get<std::array<double, 3>>();
                            origin.at(mover.at("axis").get<unsigned>()) += exit_offsets_q4[j] / 16.0;
                            if (const auto extra = mover.value("extraOffset", 0u))
                                for (std::size_t k = 0; k < mover.at("extraAxes").size(); ++k)
                                    origin.at(k) += exit_offsets_q4.at(extra + k) / 16.0;
                            play_sound(sound, gw(0xf100 + j), 2, 255, 64, Vec3{origin[0], origin[1], origin[2]});
                        }
                    }
                }
                continue;
            }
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
