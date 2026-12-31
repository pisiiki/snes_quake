#pragma once

#include "aliases.hpp"
#include "gameplay_start_torches.hpp"

namespace quake_bsp_reference {

// Keep scenery out of the key pickup, combat pose budget and native sprite
// directory. Each family shares one set of rasters and one animation clock.
struct CastleFlameGroup
{
    Json animation;
    std::size_t sprite_base{};
    std::size_t first{};
    std::size_t last{};

    void update(AliasAssets& aliases, unsigned tick) const
    {
        const auto sprite = sprite_base + start_torch_frame(animation, tick);
        for (auto index = first; index < last; ++index)
            aliases.static_states.at(index).sprite = static_cast<std::uint16_t>(sprite);
    }
};

inline std::vector<CastleFlameGroup> load_castle_flames(AliasAssets& aliases, const GameplayAssets& assets)
{
    if (!assets.manifest.contains("referenceFlames"))
        fail("E1M2 scenery requires a fresh export with export_quake_gameplay_assets.py");
    const auto& pixels = assets.payloads.at("QuakeBSPCastleFlames.bin");
    std::size_t offset = 0;
    std::vector<CastleFlameGroup> groups;
    for (const auto& family : assets.manifest.at("referenceFlames"))
    {
        const auto name = family.at("model").get<std::string>();
        const auto model = static_cast<std::size_t>(
            std::ranges::find(aliases.model_names, name) - aliases.model_names.begin());
        const bool packaged = model < aliases.model_names.size();
        const auto& poses = family.at("poses");
        if (model >= 64 || poses.size() != 6 || aliases.sprites.size() + poses.size() >= kAliasDirectionalTag ||
            family.at("animationFrames") != Json::array({0, 1, 2, 3, 4, 5}) ||
            family.at("animationEndTicks") != Json::array({6, 12, 18, 24, 30, 36}))
            fail("invalid E1M2 flame group");
        if (!packaged)
        {
            aliases.model_names.push_back(name);
            aliases.model_kinds.emplace_back("mdl");
            aliases.model_rotates.push_back(false);
        }
        CastleFlameGroup group{family, aliases.sprites.size(), aliases.static_states.size()};
        if (packaged)
            group.sprite_base = static_cast<std::size_t>(
                std::ranges::find(aliases.sprites, model, &AliasSprite::model) - aliases.sprites.begin());
        std::size_t frame = 0;
        for (const auto& pose : poses)
        {
            AliasSprite sprite;
            sprite.model = static_cast<std::uint8_t>(model);
            sprite.frame = pose.at("frame").get<std::uint8_t>();
            sprite.width = pose.at("width").get<std::uint8_t>();
            sprite.height = pose.at("height").get<std::uint8_t>();
            sprite.world_width = pose.at("worldWidth").get<std::uint8_t>();
            sprite.world_height = pose.at("worldHeight").get<std::uint8_t>();
            sprite.left = pose.at("left").get<std::int16_t>();
            sprite.top = pose.at("top").get<std::int16_t>();
            sprite.reference_flame = true;
            const auto count = std::size_t(sprite.width) * sprite.height;
            if (!count || count > pixels.size() - offset || sprite.frame != frame)
                fail("invalid E1M2 flame raster");
            sprite.pixels.reserve(count);
            for (std::size_t i = 0; i < count; ++i)
                sprite.pixels.push_back(static_cast<std::uint8_t>(pixels[offset++] - 1U));
            if (packaged)
            {
                auto& native = aliases.sprites.at(group.sprite_base + frame);
                if (native.model != sprite.model || native.frame != frame || native.view ||
                    native.width != sprite.width || native.height != sprite.height ||
                    native.world_width != sprite.world_width || native.world_height != sprite.world_height ||
                    native.left != sprite.left || native.top != sprite.top || native.pixels != sprite.pixels)
                    fail("E1M2 cartridge flame disagrees with the reference bake");
                native.reference_flame = true;
            }
            else
                aliases.sprites.push_back(std::move(sprite));
            ++frame;
        }
        for (const auto& actor : family.at("actors"))
        {
            aliases.static_entity_ids.push_back(actor.at("entityNumber").get<int>());
            aliases.static_states.push_back(
                {0, actor.at("renderOriginQ2").get<std::array<std::int16_t, 3>>(), 0, 64});
        }
        group.last = aliases.static_states.size();
        groups.push_back(std::move(group));
    }
    if (groups.size() != 2 || groups[0].last - groups[0].first != 8 ||
        groups[1].last - groups[1].first != 16 || offset != pixels.size())
        fail("incomplete E1M2 flame roster");
    return groups;
}

} // namespace quake_bsp_reference
