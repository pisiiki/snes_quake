#include "gameplay_internal.hpp"

#include <algorithm>

namespace quake_bsp_reference {

// Two trigger pairs share the duration of a teleport_use. The source position
// belongs to the event, not to the moving monster. Keep both fog emitters
// and the short-lived teledeath volume after the monster has left.
void GameplaySession::Impl::ambush_tick(unsigned elapsed)
{
    const auto base = constant("QC_CASTLE_AMBUSH");
    const auto relay = constant("QC_AMBUSH_RELAY");
    const auto decay = [elapsed](GameWord& timer) {
        timer = timer > elapsed ? gw(timer - elapsed) : 0;
    };
    decay(e(0, base + 2));
    decay(e(0, base + 4));
    if (alert_uses & (1u << constant("QC_CASTLE_SHOT_GROUP")))
        e(0, base + 2) = 13;
    if (skill_active >= 2 && !e(0, base) && gs(field(relay, "HEALTH")) <= 0)
    {
        e(0, base) = 1;
        e(0, base + 4) = 13;
        const auto& portals = metadata().at("stockExitMachinery").at("ambushes");
        // The BSP places the second trigger's recipient first.
        for (auto index : {3, 2})
            monster_use(gw(portals.at(index).at("slot").get<int>() * 512), field(relay, "ENEMY"));
    }
    for (int i = 0; i < 4; ++i)
    {
        const auto row = base + 6 + 10*i;
        const auto armed = e(0, base + 2 + (i / 2) * 2);
        auto& owner = e(0, row);
        auto& life = e(0, row + 2);
        if (!life && !armed)
            continue;
        const auto& portal = metadata().at("stockExitMachinery").at("ambushes").at(i);
        const auto destination = portal.at("originQ3").get<GamePoint>();
        if (life)
        {
            const bool death_active = life > 9;
            decay(life);
            if (death_active && life <= 9)
            {
                // Both spawn_tfog callbacks play a random sample after 0.2 s.
                GamePoint source{};
                for (unsigned axis = 0; axis < 3; ++axis)
                    source[axis] = gs(e(0, row + 4 + 2*axis));
                const auto fog = portal.at("fogQ3").get<GamePoint>();
                for (int end = 0; end < 2; ++end)
                {
                    const auto cue = 1 + random() * 5 / 64;
                    ++sounds;
                    play_sound("misc/r_tele" + std::to_string(cue) + ".wav", gw(0x5800 + 2*i + end),
                               2, 255, 64, sound_position_q3(end ? fog : source));
                }
            }
        }
        else
        {
            const auto low = portal.at("minQ3").get<GamePoint>(), high = portal.at("maxQ3").get<GamePoint>();
            for (auto actor = constant("QC_GRUNT"); actor < constant("QC_GRUNT_DROP"); actor += 512)
            {
                if (field(actor, "SOLID") != 3 * 64 || gs(field(actor, "HEALTH")) <= 0)
                    continue;
                bool overlaps = true;
                for (unsigned axis = 0; axis < 3; ++axis)
                    overlaps &= gs(field(actor, "ABSMIN", axis)) <= high[axis] &&
                                gs(field(actor, "ABSMAX", axis)) >= low[axis];
                if (!overlaps)
                    continue;
                owner = gw(actor);
                life = 22;
                global("SELF") = owner;
                for (unsigned axis = 0; axis < 3; ++axis)
                {
                    e(0, row + 4 + 2*axis) = field(actor, "ORIGIN", axis);
                    field(actor, "ANGLES", axis) = axis == 1 ? portal.at("yawQ6").get<GameWord>() : 0;
                }
                field(actor, "FLAGS") &= gw(~512);
                grunt_store_origin(owner, destination);
                break;
            }
        }
        if (life <= 9)
            continue;
        // The new volume is one unit larger than the owner's hull. Linking
        // both edicts adds one more unit per side, for three units in total.
        for (std::int64_t actor = 512; actor < constant("QC_GRUNT_DROP");
             actor = actor == 512 ? constant("QC_GRUNT") : actor + 512)
        {
            if (actor == owner || gs(field(actor, "HEALTH")) <= 0 || !field(actor, "TAKEDAMAGE"))
                continue;
            bool overlaps = true;
            for (unsigned axis = 0; axis < 3; ++axis)
            {
                const int delta = gs(field(actor, "ORIGIN", axis)) - destination[axis];
                const int lo = actor == 512 ? (axis == 2 ? -24 : -16)*8 : gs(field(actor, "MINS", axis));
                const int hi = actor == 512 ? (axis == 2 ? 32 : 16)*8 : gs(field(actor, "MAXS", axis));
                overlaps &= delta + lo <= gs(field(owner, "MAXS", axis)) + 24 &&
                            delta + hi >= gs(field(owner, "MINS", axis)) - 24;
            }
            if (!overlaps)
                continue;
            // tdeath_touch protects a player occupying the destination.
            const auto victim = actor == 512 ? owner : gw(actor);
            if (gs(field(victim, "HEALTH")) <= 0)
                continue;
            field(victim, "HEALTH") = gw(-99*64);
            global("OTHER") = g(8) = victim;
            global("SELF") = g(14) = gw(constant("QC_GRUNT_DROP"));
            global("TIME") = clock;
            budget = 4096;
            invoke(gw(constant("QC_AMBUSH_KILLED")));
        }
    }
}

void GameplaySession::Impl::ambush_poses(GameplayRenderSnapshot& result, std::size_t capacity) const
{
    const auto base = constant("QC_CASTLE_AMBUSH");
    for (int i = 0; i < 4; ++i)
    {
        const auto row = base + 6 + 10*i;
        const int life = e(0, row + 2);
        if (!life)
            continue;
        const auto fog = metadata().at("stockExitMachinery").at("ambushes").at(i).at("fogQ3").get<GamePoint>();
        const int frame = ((22 - life) * 20 + 16) / 64;
        for (int part = 0; part < 6 && result.actors.size() < capacity; ++part)
        {
            GameplayActorPose pose;
            pose.entity = gw(0x5800 + 6*i + part);
            pose.model = "effects/te_teleport.spr";
            pose.mdl_frame = gw(3*frame + part % 3);
            pose.sprite_row = unsigned(constant("QC_CASTLE_FOG_ROW")) + pose.mdl_frame;
            pose.visible = true;
            for (unsigned axis = 0; axis < 3; ++axis)
            {
                const int q3 = part < 3 ? gs(e(0, row + 4 + 2*axis)) : fog[axis];
                pose.origin_q3[axis] = gs(q3);
                pose.render_origin_q2[axis] = gs(game_asr(q3 - (axis == 2 ? 176 : 0) + 16, 5));
            }
            result.actors.push_back(std::move(pose));
        }
    }
}

} // namespace quake_bsp_reference
