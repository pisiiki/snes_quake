#include "gameplay_internal.hpp"

namespace quake_bsp_reference {

void GameplaySession::Impl::gib_capture(bool head)
{
    const auto actor = global("SELF");
    const auto source = head ? actor : gw(constant("QC_GRUNT_DROP"));
    unsigned record = gib_records;
    if (!head)
    {
        for (record += gib_size; record < 512 && e(actor, record); record += gib_size)
            ;
        if (record >= 512)
            throw std::runtime_error("stock death spawned more than three fragments");
    }
    if (head && constant("QC_SCRAG_FIRST"))
        e(actor, gib_records + gib_size) = 0; // pending volley and first fragment share this word
    const auto model_count = unsigned(constant("QC_GIB_HEADS", 2)) + 3;
    unsigned model = 0;
    while (model < model_count && field(source, "MODEL") != constant("QC_GIB_MODEL_" + std::to_string(model)))
        ++model;
    if (model == model_count)
        throw std::runtime_error("unbound overkill model");
    e(actor, record) = head ? 0xffff : gw(field(source, "NEXTTHINK") - global("TIME"));
    e(actor, record + gib_row) = gw(constant("QC_GIB_FIRST_ROW") + model) | (head ? 0x8000 : 0);
    for (unsigned axis = 0; axis < 3; ++axis)
    {
        e(actor, record + gib_origin + axis * 2) = field(source, "ORIGIN", axis);
        e(actor, record + gib_velocity + axis * 2) = field(source, "VELOCITY", axis);
        e(actor, record + gib_angles + axis * 2) = head ? field(source, "ANGLES", axis) : 0;
        e(actor, record + gib_spin + axis * 2) = field(source, "AVELOCITY", axis);
    }
}

void GameplaySession::Impl::gib_advance(GameWord actor, unsigned elapsed_units)
{
    for (unsigned piece = 0; piece < 4; ++piece)
    {
        const unsigned record = gib_records + piece * gib_size;
        auto& life = e(actor, record);
        if (piece)
            life -= static_cast<GameWord>(std::min<unsigned>(life, elapsed_units));
        if (life)
            gib_toss(actor, record, piece == 0);
    }
}

void GameplaySession::Impl::gib_toss(GameWord actor, unsigned record, bool head)
{
    auto value = [&](unsigned field, unsigned axis) -> GameWord& {
        return e(actor, record + field + 2 * axis);
    };
    if (!(value(gib_velocity, 0) | value(gib_velocity, 1) | value(gib_velocity, 2)))
        return;
    GamePoint from{}, to{};
    for (unsigned axis = 0; axis < 3; ++axis)
    {
        auto& velocity = value(gib_velocity, axis);
        velocity = gw(std::clamp<int>(gs(velocity), -2000 * 8, 2000 * 8) - (axis == 2 ? 40 * 8 : 0));
        auto& angle = value(gib_angles, axis);
        int turn = gs(angle) + gs(value(gib_spin, axis)) * 2 / 5;
        angle = gw((turn + 360 * 64) % (360 * 64));
        const auto origin = gs(value(gib_origin, axis));
        from[axis] = head ? gs(2 * (origin + (axis == 2 ? 24 * 8 : 0))) : origin;
        to[axis] = gs(from[axis] + gs(velocity) / (head ? 10 : 20));
    }
    const auto sweep = trace(from, to, !head);
    for (unsigned axis = 0; axis < 3; ++axis)
        value(gib_origin, axis) = gw(head ? game_asr(gs(sweep.result[axis] + 1), 1) - (axis == 2 ? 24 * 8 : 0)
                                          : sweep.result[axis]);
    if (sweep.hit)
    {
        std::int32_t dot = 0;
        for (unsigned axis = 0; axis < 3; ++axis)
            dot += gs(value(gib_velocity, axis)) * sweep.normal[axis];
        const auto projection = game_asr(dot, 14);
        const auto backoff = projection + game_asr(projection, 1);
        for (unsigned axis = 0; axis < 3; ++axis)
            value(gib_velocity, axis) = gw(value(gib_velocity, axis) - game_asr(backoff * sweep.normal[axis], 14));
        if (sweep.normal[2] >= 11469 && gs(value(gib_velocity, 2)) < 60 * 8)
        {
            if (head)
                field(actor, "FLAGS") |= 512;
            for (unsigned axis = 0; axis < 3; ++axis)
                value(gib_velocity, axis) = value(gib_spin, axis) = 0;
        }
    }
    if (head)
        for (unsigned axis = 0; axis < 3; ++axis)
        {
            field(actor, "ORIGIN", axis) = value(gib_origin, axis);
            field(actor, "VELOCITY", axis) = value(gib_velocity, axis);
            field(actor, "ANGLES", axis) = value(gib_angles, axis);
            field(actor, "AVELOCITY", axis) = value(gib_spin, axis);
        }
}

void GameplaySession::Impl::ogre_spray()
{
    // SpawnMeatSpray consumes the same impulse even when visual capacity is full.
    const auto up = 250 * 8 + random() * 50 * 8 / 64;
    constexpr int spin[] = {3000, 1000, 2000};
    for (int i = 0; i < constant("QC_OGRE_SPRAYS"); ++i)
    {
        const auto row = gib_records + i*gib_size;
        if (e(spray_actor, row))
            continue;
        e(spray_actor, row) = 64;
        e(spray_actor, row + gib_row) = gw(constant("QC_OGRE_SPRAY_ROW"));
        for (unsigned axis = 0; axis < 3; ++axis)
        {
            e(spray_actor, row + gib_origin + 2*axis) = g(8 + 2*axis);
            e(spray_actor, row + gib_velocity + 2*axis) =
                gw(game_asr(gs(g(14 + 2*axis)), 3) + (axis == 2 ? up : 0));
            e(spray_actor, row + gib_spin + 2*axis) = gw(spin[axis] * 8);
            e(spray_actor, row + gib_angles + 2*axis) = 0;
        }
        break;
    }
    g(2) = g(4) = g(6) = 0;
}

void GameplaySession::Impl::ogre_effects_tick(unsigned elapsed_units)
{
    for (int i = 0; i < constant("QC_OGRE_BURSTS"); ++i)
        if (auto& life = e(burst_actor, gib_records + 8*i); life)
            --life;
    for (int i = 0; i < constant("QC_OGRE_SPRAYS"); ++i)
    {
        const auto row = gib_records + i*gib_size;
        auto& life = e(spray_actor, row);
        life -= gw(std::min<unsigned>(life, elapsed_units));
        if (life)
            gib_toss(spray_actor, row, false);
    }
}

Json GameplaySession::Impl::ogre_effect_state() const
{
    auto result = Json::array();
    auto append = [&](GameWord actor, unsigned size, int count) {
        const bool spray = actor == spray_actor;
        for (int i = 0; i < count; ++i)
        {
            const auto row = gib_records + size*i;
            if (!e(actor, row))
                continue;
            auto vector = [&](unsigned field) {
                return GamePoint{gs(e(actor, row + field)), gs(e(actor, row + field + 2)),
                                 gs(e(actor, row + field + 4))};
            };
            Json entry = {{"type", spray ? "spray" : "burst"}, {"slot", i}, {"life", e(actor, row)},
                          {"originQ3", vector(spray ? gib_origin : 2)}};
            if (spray)
            {
                entry["velocityQ3"] = vector(gib_velocity);
                entry["anglesQ6"] = vector(gib_angles);
                entry["spinQ3"] = vector(gib_spin);
                entry["spriteRow"] = e(actor, row + gib_row);
            }
            result.push_back(std::move(entry));
        }
    };
    append(spray_actor, gib_size, int(constant("QC_OGRE_SPRAYS")));
    append(burst_actor, 8, int(constant("QC_OGRE_BURSTS")));
    return result;
}

void GameplaySession::Impl::ogre_effect_poses(GameplayRenderSnapshot& result, std::size_t capacity) const
{
    auto append = [&](GameWord actor, unsigned offset, GameplayActorPose pose) {
        pose.visible = true;
        for (unsigned axis = 0; axis < 3; ++axis)
        {
            pose.origin_q3[axis] = gs(e(actor, offset + 2*axis));
            pose.render_origin_q2[axis] = gs(game_asr(int(pose.origin_q3[axis]) - (axis == 2 ? 176 : 0) + 16, 5));
        }
        result.actors.push_back(std::move(pose));
    };
    for (int i = 0; i < constant("QC_OGRE_SPRAYS") && result.actors.size() < capacity; ++i)
    {
        const auto row = gib_records + i*gib_size;
        if (!e(spray_actor, row))
            continue;
        GameplayActorPose pose;
        pose.entity = gw(0x6000 + i);
        pose.model = "progs/zom_gib.mdl";
        pose.sprite_row = e(spray_actor, row + gib_row);
        pose.yaw = std::uint8_t(e(spray_actor, row + gib_angles + 2) / 90);
        append(spray_actor, row + gib_origin, std::move(pose));
    }
    for (int i = 0; i < constant("QC_OGRE_BURSTS"); ++i)
    {
        const auto row = gib_records + 8*i;
        const int life = e(burst_actor, row);
        if (!life)
            continue;
        const auto burst_phase = constant("QC_OGRE_BURST_PHASES") - (life + 1)/2;
        const auto end = constant("QC_OGRE_BURST_" + std::to_string(burst_phase + 1));
        for (auto tile = constant("QC_OGRE_BURST_" + std::to_string(burst_phase));
             tile < end && result.actors.size() < capacity; ++tile)
        {
            GameplayActorPose pose;
            pose.entity = gw(0x6100 + 256*i + tile - constant("QC_OGRE_BURST_0"));
            pose.model = "effects/explobox-particles.spr";
            pose.sprite_row = unsigned(tile);
            pose.mdl_frame = gw(tile - constant("QC_OGRE_BURST_0"));
            append(burst_actor, row + 2, std::move(pose));
        }
    }
}
} // namespace quake_bsp_reference
