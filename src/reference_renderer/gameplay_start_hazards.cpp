#include "gameplay_internal.hpp"

namespace quake_bsp_reference {
namespace {
constexpr GameWord kPlayer = 512;
constexpr int kFireballLifetime = 100;
constexpr int kStartFireballGravity = 800 * 16 / (20 * 20);
}

void GameplaySession::Impl::start_hazards_init()
{
    start_lava_nodes.clear();
    start_lava_level = start_lava_wait = start_fireball_phase = 0;
    start_lava_damage_events = start_fireball_spawned = start_fireball_player_hits = 0;
    start_fireball_world_hits = start_fireball_expired = 0;
    start_lava_wet = false;
    start_fireballs = {};
    start_fireball_emitters = {};
    const auto& game = metadata();
    if (!game.contains("startHazards"))
        return;
    const auto& hazard = game.at("startHazards");
    const auto& lava = hazard.at("lava");
    start_lava_nodes = lava.at("nodes").get<decltype(start_lava_nodes)>();
    start_lava_root = lava.at("root").get<int>();
    start_lava_min = lava.at("minQ4").get<GamePoint>();
    start_lava_max = lava.at("maxQ4").get<GamePoint>();
    if (start_lava_root < 0 || std::size_t(start_lava_root) >= start_lava_nodes.size())
        throw std::runtime_error("invalid START lava root");
    for (std::size_t index = 0; index < start_lava_nodes.size(); ++index)
        for (const int child : {start_lava_nodes[index][4], start_lava_nodes[index][5]})
            if (child != -1 && child != -5 && (child < 0 || std::size_t(child) >= index))
                throw std::runtime_error("invalid START lava child");
    const auto& emitters = hazard.at("emitters");
    if (emitters.size() != start_fireball_emitters.size())
        throw std::runtime_error("invalid START fireball emitter roster");
    start_fireball_rng = 0x5a61;
    for (std::size_t index = 0; index < emitters.size(); ++index)
    {
        auto& emitter = start_fireball_emitters[index];
        emitter.origin = emitters[index].at("originQ4").get<GamePoint>();
        emitter.speed = emitters[index].at("speed").get<int>() * 16 / 20;
        emitter.wait = 1 + (100 * start_fireball_random() >> 8);
    }
}

bool GameplaySession::Impl::start_lava_contains(const GamePoint& point) const
{
    if (start_lava_nodes.empty())
        return false;
    for (unsigned axis = 0; axis < point.size(); ++axis)
        if (point[axis] < start_lava_min[axis] || point[axis] > start_lava_max[axis])
            return false;
    int node = start_lava_root;
    while (node >= 0)
    {
        const auto [nx, ny, nz, plane, front, back] = start_lava_nodes.at(std::size_t(node));
        node = nx * point[0] + ny * point[1] + nz * point[2] >= plane ? front : back;
    }
    return node == -5;
}

int GameplaySession::Impl::start_lava_at(const GamePoint& eye) const
{
    int level = 0;
    for (const auto height : {-45, -18, 0})
    {
        auto point = eye;
        point[2] = gs(eye[2] + height * 16);
        if (!start_lava_contains(point))
            break;
        ++level;
    }
    return level;
}

int GameplaySession::Impl::start_fireball_random()
{
    start_fireball_rng = gw((start_fireball_rng >> 1) ^ ((start_fireball_rng & 1) ? 0xb400 : 0));
    return start_fireball_rng & 255;
}

void GameplaySession::Impl::start_hazards_tick(int elapsed_units)
{
    start_lava_effects(elapsed_units);
    if (!queued_input)
    {
        start_fireball_phase += 20;
        if (start_fireball_phase < 64)
            return;
        start_fireball_phase -= 64;
    }
    start_fireball_step();
}

void GameplaySession::Impl::start_lava_effects(int elapsed_units)
{
    if (gs(player("HEALTH")) <= 0)
        return;
    start_lava_level = start_lava_at(walk.pending ? walk.pending_xyz : camera);
    start_lava_wait -= elapsed_units;
    if (start_lava_wait < 0)
    {
        start_lava_wait = 0;
        if (start_lava_level)
        {
            // Strictly past 0.2 seconds means at least 13 elapsed Q6 units.
            start_lava_wait = player("RADSUIT_FINISHED") > clock ? 64 : 12;
            ++start_lava_damage_events;
            field(kPlayer, "HEALTH") = gw(gs(player("HEALTH")) - environmental_damage(10 * start_lava_level));
            damage_flash = 4;
        }
    }
    if (start_lava_wet != (start_lava_level != 0))
    {
        start_lava_wet = start_lava_level != 0;
        if (start_lava_wet)
            start_lava_wait = 0;
        ++sounds;
        play_sound(start_lava_wet ? "player/inlava.wav" : "misc/outwater.wav", kPlayer, 4);
    }
}

void GameplaySession::Impl::start_fireball_step()
{
    for (auto& ball : start_fireballs)
    {
        if (!ball.life)
            continue;
        if (!--ball.life)
        {
            ++start_fireball_expired;
            continue;
        }
        ball.velocity[2] = gs(ball.velocity[2] - kStartFireballGravity);
        GamePoint from{}, to{}, next{};
        for (unsigned axis = 0; axis < 3; ++axis)
        {
            const auto bias = axis == 2 ? 22 * 16 : 0;
            const auto point = gs(ball.origin[axis] + bias);
            next[axis] = gs(ball.origin[axis] + ball.velocity[axis]);
            from[axis] = gs(game_asr(point, 1));
            to[axis] = gs(game_asr(gs(point + ball.velocity[axis]), 1));
        }
        auto hit = trace(from, to, true, false);
        global("TRACE_ENT") = 0;
        if (gs(player("HEALTH")) > 0)
            trace_actors(hit, from, to, kPlayer);
        if (global("TRACE_ENT") == kPlayer)
        {
            ++start_fireball_player_hits;
            field(kPlayer, "HEALTH") = gw(gs(player("HEALTH")) - environmental_damage(20));
            damage_flash = 4;
        }
        else if (hit.fraction < 4096)
            ++start_fireball_world_hits;
        else
        {
            ball.origin = next;
            continue;
        }
        ball.life = 0;
    }
    for (std::size_t index = 0; index < start_fireball_emitters.size(); ++index)
        if (!--start_fireball_emitters[index].wait)
            start_fireball_spawn(index);
}

void GameplaySession::Impl::start_fireball_spawn(std::size_t index)
{
    auto& emitter = start_fireball_emitters.at(index);
    auto& ball = start_fireballs.at(index * 2 + (start_fireballs.at(index * 2).life != 0));
    ball.origin = emitter.origin;
    for (unsigned axis = 0; axis < 2; ++axis)
        ball.velocity[axis] = gs((80 * start_fireball_random() >> 8) - 40);
    ball.velocity[2] = gs(emitter.speed + (160 * start_fireball_random() >> 8));
    ball.life = kFireballLifetime;
    ++start_fireball_spawned;
    emitter.wait = 60 + (100 * start_fireball_random() >> 8);
}
} // namespace quake_bsp_reference
