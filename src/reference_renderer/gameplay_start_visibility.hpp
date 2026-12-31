#pragma once

#include "gameplay.hpp"
#include <bit>

namespace quake_bsp_reference {

// Canonical static map data, expanded from the authored BSP by the asset
// builder. START joins liquid neighbors and conservative quantized-leaf contacts.
class GameplayStartVisibility
{
  public:
    GameplayStartVisibility(const GameplayAssets& assets, std::size_t face_count)
    {
        const auto& payloads = assets.payloads;
        const auto& metadata = payloads.at("QuakeBSPMetadata.json");
        const auto world = Json::parse(metadata).at("world");
        const auto& pvs = world.at("packing").at("face_pvs");
        if (pvs.contains("camera_leaf_union") && pvs.at("camera_leaf_union").contains("liquidContactRows"))
            for (const auto& entry : pvs.at("camera_leaf_union").at("liquidContactRows"))
                contact_rows_.emplace(entry.at("packedLeaf").get<std::size_t>(),
                                      entry.at("sourceLeaves").get<std::vector<std::size_t>>());
        root_ = world.at("root_node").get<std::int16_t>();
        row_bytes_ = (face_count + 7) / 8;
        directory_ = payloads.at(pvs.at("directory_file").get<std::string>());
        guards_ = payloads.at("QuakeBSPWorldPVSGuards.bin");
        if (row_bytes_ != pvs.at("decoded_row_bytes").get<std::size_t>() || directory_.empty() ||
            directory_.size() != 8 * pvs.at("row_count").get<std::size_t>() || guards_.size() % 3)
            fail("invalid START face visibility directory");
        first_bank_ = directory_[6]; // The first row starts the first source bank.
        for (const auto& chunk : pvs.at("chunks"))
            chunks_.emplace_back(payloads.at(chunk.at("file").get<std::string>()));
        for (std::size_t guard = 0; guard < guards_.size(); guard += 3)
            if (read_u16(guards_, guard) >= row_bytes_)
                fail("START visibility guard escapes its face row");
    }

    std::int16_t root() const { return root_; }

    std::vector<std::uint8_t> row(std::size_t leaf, bool contact = false) const
    {
        if (leaf >= directory_.size() / 8)
            fail("START view leaf escapes its visibility directory");
        const std::size_t record = leaf * 8;
        const auto bank = directory_[record + 6];
        const auto address = read_u16(directory_, record);
        const auto length = read_u16(directory_, record + 2);
        if (bank < first_bank_ || static_cast<std::size_t>(bank - first_bank_) >= chunks_.size() || address < 0x8000)
            fail("invalid START visibility row address");
        const auto chunk = chunks_[bank - first_bank_];
        const std::size_t start = address - 0x8000;
        if (start > chunk.size() || length > chunk.size() - start)
            fail("START visibility row escapes its source bank");
        const auto encoded = chunk.subspan(start, length);
        std::vector<std::uint8_t> decoded;
        decoded.reserve(row_bytes_);
        for (std::size_t i = 0; i < encoded.size(); ++i)
        {
            const auto value = encoded[i];
            if (decoded.size() == row_bytes_)
                fail("START visibility row has trailing data");
            if (value)
            {
                decoded.push_back(value);
                continue;
            }
            if (++i == encoded.size() || !encoded[i] || encoded[i] > row_bytes_ - decoded.size())
                fail("invalid START visibility zero run");
            decoded.resize(decoded.size() + encoded[i], 0);
        }
        if (decoded.size() != row_bytes_)
            fail("incomplete START visibility row");
        for (std::size_t guard = 0; guard < guards_.size(); guard += 3)
            decoded[read_u16(guards_, guard)] |= guards_[guard + 2];
        unsigned faces = 0;
        for (const auto byte : decoded)
            faces += std::popcount(byte);
        if (faces != read_u16(directory_, record + 4))
            fail("START visibility face count changed during decoding");
        if (contact && contact_rows_.contains(leaf))
            for (const auto source : contact_rows_.at(leaf))
            {
                const auto extra = row(source);
                for (std::size_t i = 0; i < row_bytes_; ++i)
                    decoded[i] |= extra[i];
            }
        return decoded;
    }

  private:
    // The owning GameplayAssets stay alive with the renderer.
    std::span<const std::uint8_t> directory_, guards_;
    std::vector<std::span<const std::uint8_t>> chunks_;
    std::map<std::size_t, std::vector<std::size_t>> contact_rows_;
    std::int16_t root_{};
    std::size_t row_bytes_{};
    std::uint8_t first_bank_{};
};

} // namespace quake_bsp_reference
