#include "GrowUp.h"

#include "PCH.h"
#include "SaveCopy.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <mutex>
#include <new>
#include <optional>
#include <thread>
#include <unordered_map>
#include <unordered_set>

// GROWING UP: an adult body that still looks like the child it was.
//
// THE CHILD'S LOOKS ARE READ, NEVER INVENTED. Whatever supplies a child's face -
// SkyChild, vanilla, another mod - the engine draws it from the FaceGen mesh of
// the record the child was spawned from. That file names the eye texture and
// carries the hair tint, so it is read directly, and the child does not have to
// be loaded or ever have been seen. A face mod that builds heads at runtime
// instead has no file, and then the same facts come from the record.
//
// THE ADULT IS BUILT FROM WHAT SKYRIM ALREADY HAS. The face shape is one of the
// adult race's own character-creation presets - hand-made vanilla faces, chosen
// the same way for a given child every time - and only the colouring is carried
// over: the eyes the race offers that use the same texture, the nearest hair
// colour the game defines, and the child's own skin tone. Nothing is generated
// or exaggerated, so nobody grows up looking like something else.
//
// THE PLAN IS A STRING THE SCRIPT KEEPS. Skyrim does not save appearance changes
// to an NPC record, so the look is re-applied to the adult's record on every
// load. Forms are written plugin|local-id so the plan survives a changed load
// order.
namespace Kinship::GrowUp {

    namespace {

        constexpr auto kScript = "SNKin_Native";

        std::string Lower(std::string_view a_in) {
            std::string out(a_in);
            std::transform(out.begin(), out.end(), out.begin(),
                           [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
            return out;
        }

        // "Actors\Character\Eyes\EyeGreen.dds" -> "eyegreen"
        std::string TextureStem(std::string_view a_path) {
            auto slash = a_path.find_last_of("\\/");
            if (slash != std::string_view::npos) {
                a_path.remove_prefix(slash + 1);
            }
            auto dot = a_path.find_last_of('.');
            if (dot != std::string_view::npos) {
                a_path = a_path.substr(0, dot);
            }
            return Lower(a_path);
        }

        std::string FormKey(const RE::TESForm* a_form) {
            if (!a_form) {
                return "";
            }
            const auto* file = a_form->GetFile(0);
            if (!file) {
                return "";
            }
            return fmt::format("{}|{:06X}", file->GetFilename(), a_form->GetLocalFormID());
        }

        RE::TESForm* FromKey(std::string_view a_key) {
            auto bar = a_key.find('|');
            if (bar == std::string_view::npos) {
                return nullptr;
            }
            auto plugin = a_key.substr(0, bar);
            auto idText = std::string(a_key.substr(bar + 1));
            RE::FormID id = 0;
            try {
                id = static_cast<RE::FormID>(std::stoul(idText, nullptr, 16));
            } catch (...) {
                return nullptr;
            }
            auto* dh = RE::TESDataHandler::GetSingleton();
            return dh ? dh->LookupForm(id, plugin) : nullptr;
        }

        std::unordered_map<std::string, std::string> ParsePlan(std::string_view a_plan) {
            std::unordered_map<std::string, std::string> out;
            while (!a_plan.empty()) {
                auto semi = a_plan.find(';');
                auto pair = a_plan.substr(0, semi);
                auto eq = pair.find('=');
                if (eq != std::string_view::npos) {
                    out.emplace(std::string(pair.substr(0, eq)), std::string(pair.substr(eq + 1)));
                }
                if (semi == std::string_view::npos) {
                    break;
                }
                a_plan.remove_prefix(semi + 1);
            }
            return out;
        }

        struct ChildLook {
            std::string eyeStem;            // texture stem, "" when unknown
            bool        haveHair = false;
            RE::NiColor hair{};             // 0..1
            RE::Color   skin{};
            std::string source = "nothing"; // what the facts were read from
        };

        // THE FACEGEN FILE, the face the engine actually draws for this record.
        // Keyed to the record's ORIGINATING plugin and local id, which is why a
        // patch like SkyChild's replaces the file and not the path.
        bool ReadFaceGenFile(const RE::TESNPC* a_root, ChildLook& a_out) {
            const auto* file = a_root ? a_root->GetFile(0) : nullptr;
            if (!file) {
                return false;
            }
            const auto path = fmt::format(R"(actors\character\FaceGenData\FaceGeom\{}\{:08X}.nif)",
                                          file->GetFilename(), a_root->GetLocalFormID());
            RE::NiPointer<RE::NiNode>                  node;
            RE::BSModelDB::DBTraits::ArgsType          args{};
            const auto rc = RE::BSModelDB::Demand(path.c_str(), node, args);
            if (rc != RE::BSResource::ErrorCode::kNone || !node) {
                SKSE::log::info("GrowUp: no FaceGen file at {} ({}).", path, static_cast<int>(rc));
                return false;
            }
            bool sawAny = false;
            RE::BSVisit::TraverseScenegraphGeometries(node.get(), [&](RE::BSGeometry* a_geo) {
                auto* prop = a_geo->GetGeometryRuntimeData().shaderProperty.get();
                auto* lsp = prop ? netimmerse_cast<RE::BSLightingShaderProperty*>(prop) : nullptr;
                auto* mat = lsp ? static_cast<RE::BSLightingShaderMaterialBase*>(lsp->material) : nullptr;
                if (!mat) {
                    return RE::BSVisit::BSVisitControl::kContinue;
                }
                switch (mat->GetFeature()) {
                case RE::BSShaderMaterial::Feature::kHairTint:
                    if (!a_out.haveHair) {
                        a_out.hair = static_cast<RE::BSLightingShaderMaterialHairTint*>(mat)->tintColor;
                        a_out.haveHair = true;
                        sawAny = true;
                    }
                    break;
                case RE::BSShaderMaterial::Feature::kEye:
                    if (a_out.eyeStem.empty() && mat->textureSet) {
                        const char* tex = mat->textureSet->GetTexturePath(RE::BSTextureSet::Texture::kDiffuse);
                        if (tex && *tex) {
                            a_out.eyeStem = TextureStem(tex);
                            sawAny = true;
                        }
                    }
                    break;
                default:
                    break;
                }
                return RE::BSVisit::BSVisitControl::kContinue;
            });
            if (sawAny) {
                a_out.source = "face file " + path;
            }
            return sawAny;
        }

        // THE RECORD, for whatever the file did not say. Skin always comes from
        // here: QNAM is the body's tone, and the body is what the adult keeps.
        void ReadRecord(RE::TESNPC* a_root, ChildLook& a_out) {
            if (!a_root) {
                return;
            }
            bool used = false;
            if (a_out.eyeStem.empty()) {
                if (auto* eyes = a_root->GetHeadPartByType(RE::BGSHeadPart::HeadPartType::kEyes);
                    eyes && eyes->textureSet) {
                    const char* tex = eyes->textureSet->GetTexturePath(RE::BSTextureSet::Texture::kDiffuse);
                    if (tex && *tex) {
                        a_out.eyeStem = TextureStem(tex);
                        used = true;
                    }
                }
            }
            if (!a_out.haveHair && a_root->headRelatedData && a_root->headRelatedData->hairColor) {
                const auto& c = a_root->headRelatedData->hairColor->color;
                a_out.hair = { c.red / 255.0f, c.green / 255.0f, c.blue / 255.0f };
                a_out.haveHair = true;
                used = true;
            }
            a_out.skin = a_root->bodyTintColor;
            if (used) {
                a_out.source = a_out.source == "nothing" ? "record" : a_out.source + " + record";
            }
        }

        constexpr std::array kColourWords{ "blue"sv, "brown"sv, "green"sv, "grey"sv, "gray"sv, "amber"sv,
                                           "hazel"sv, "ice"sv, "violet"sv, "red"sv, "yellow"sv, "orange"sv,
                                           "gold"sv, "silver"sv, "black"sv, "dark"sv, "light"sv, "deep"sv };

        int SharedColourWords(const std::string& a, const std::string& b) {
            int n = 0;
            for (auto w : kColourWords) {
                if (a.find(w) != std::string::npos && b.find(w) != std::string::npos) {
                    ++n;
                }
            }
            return n;
        }

        bool Unwanted(std::string_view a_editorID) {
            const auto id = Lower(a_editorID);
            return id.find("blind") != std::string::npos || id.find("bloodshot") != std::string::npos ||
                   id.find("vampire") != std::string::npos || id.find("unique") != std::string::npos;
        }

        // THE RACE'S OWN EYES THAT LOOK LIKE THE CHILD'S. Same texture first;
        // failing that, the most colour words in common ("EyesIceBlue" -> an
        // ice or blue eye). Blind, bloodshot, vampire and unique eyes are never
        // chosen: none of them is a colour.
        RE::BGSHeadPart* MatchEyes(RE::TESRace* a_race, int a_sex, const std::string& a_stem) {
            if (a_stem.empty()) {
                return nullptr;
            }
            auto* dh = RE::TESDataHandler::GetSingleton();
            const auto sexFlag = a_sex == 1 ? RE::BGSHeadPart::Flag::kFemale : RE::BGSHeadPart::Flag::kMale;
            RE::BGSHeadPart* best = nullptr;
            int              bestScore = 0;
            for (auto* hp : dh->GetFormArray<RE::BGSHeadPart>()) {
                if (!hp || hp->type != RE::BGSHeadPart::HeadPartType::kEyes) {
                    continue;
                }
                if (hp->flags.none(RE::BGSHeadPart::Flag::kPlayable) || hp->flags.none(sexFlag)) {
                    continue;
                }
                if (!hp->validRaces || !hp->validRaces->HasForm(a_race) || !hp->textureSet) {
                    continue;
                }
                if (Unwanted(hp->GetFormEditorID())) {
                    continue;
                }
                const char* tex = hp->textureSet->GetTexturePath(RE::BSTextureSet::Texture::kDiffuse);
                if (!tex || !*tex) {
                    continue;
                }
                const auto stem = TextureStem(tex);
                const int  score = stem == a_stem ? 100 : SharedColourWords(stem, a_stem);
                if (score > bestScore) {
                    best = hp;
                    bestScore = score;
                }
            }
            return best;
        }

        // THE NEAREST HAIR COLOUR THE GAME DEFINES. The race's own list when it
        // has one, every playable colour otherwise. A colour form rather than a
        // made-up one, so the plan names something that exists after a reload.
        RE::BGSColorForm* NearestHairColour(RE::TESRace* a_race, int a_sex, const RE::NiColor& a_want) {
            std::vector<RE::BGSColorForm*> pool;
            if (auto* frd = a_race->faceRelatedData[a_sex]; frd && frd->availableHairColors) {
                for (auto* c : *frd->availableHairColors) {
                    if (c) {
                        pool.push_back(c);
                    }
                }
            }
            if (pool.empty()) {
                for (auto* c : RE::TESDataHandler::GetSingleton()->GetFormArray<RE::BGSColorForm>()) {
                    if (c && c->flags.all(RE::BGSColorForm::Flag::kPlayable)) {
                        pool.push_back(c);
                    }
                }
            }
            RE::BGSColorForm* best = nullptr;
            float             bestDist = 1e9f;
            for (auto* c : pool) {
                const float dr = c->color.red / 255.0f - a_want.red;
                const float dg = c->color.green / 255.0f - a_want.green;
                const float db = c->color.blue / 255.0f - a_want.blue;
                const float d = dr * dr + dg * dg + db * db;
                if (d < bestDist) {
                    best = c;
                    bestDist = d;
                }
            }
            return best;
        }

        // FNV-1a. std::hash is not promised to stay the same between builds,
        // and a hair style picked from it has to.
        std::uint32_t StableHash(std::string_view a_text) {
            std::uint32_t h = 2166136261u;
            for (unsigned char c : a_text) {
                h = (h ^ c) * 16777619u;
            }
            return h;
        }

        // The game and its official add-ons, Creation Club included: the hair
        // a player installed a mod to replace.
        bool IsBaseGameFile(const RE::TESFile* a_file) {
            const auto name = Lower(a_file->GetFilename());
            return name == "skyrim.esm" || name == "update.esm" || name == "dawnguard.esm" ||
                   name == "hearthfires.esm" || name == "dragonborn.esm" || name.rfind("cc", 0) == 0;
        }

        // A HAIR STYLE FROM THE PLAYER'S HAIR MODS. Character creation's own
        // rules: playable, a whole style rather than another style's hairline,
        // made for this sex, and listed for this race. Anything the base game
        // ships is passed over, so the preset's vanilla hair stays only when no
        // installed mod has one. Sorted by plugin and id so a seed names the
        // same style whatever order the game loaded them in.
        RE::BGSHeadPart* PickHairStyle(RE::TESRace* a_race, int a_sex, std::uint32_t a_seed) {
            using Flag = RE::BGSHeadPart::Flag;
            const auto sexFlag = a_sex == 1 ? Flag::kFemale : Flag::kMale;
            std::vector<std::pair<std::string, RE::BGSHeadPart*>> pool;
            for (auto* hp : RE::TESDataHandler::GetSingleton()->GetFormArray<RE::BGSHeadPart>()) {
                if (!hp || hp->type.get() != RE::BGSHeadPart::HeadPartType::kHair ||
                    !hp->flags.all(Flag::kPlayable) || hp->flags.any(Flag::kIsExtraPart) ||
                    !hp->flags.all(sexFlag) || !hp->validRaces || !hp->validRaces->HasForm(a_race)) {
                    continue;
                }
                const auto* file = hp->GetFile(0);
                if (!file || IsBaseGameFile(file)) {
                    continue;
                }
                if (const auto* id = hp->GetFormEditorID(); id && Lower(id).find("bald") != std::string::npos) {
                    continue;
                }
                pool.emplace_back(Lower(FormKey(hp)), hp);
            }
            std::sort(pool.begin(), pool.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
            // TEST LOGGING
            SKSE::log::info("GrowUp: {} modded {} hair style(s) for {}.", pool.size(), a_sex == 1 ? "female" : "male",
                            a_race->GetFormEditorID());
            return pool.empty() ? nullptr : pool[a_seed % pool.size()].second;
        }

        bool UsableAdultRace(RE::TESRace* a_race, int a_sex) {
            if (!a_race || a_race->IsChildRace()) {
                return false;
            }
            auto* frd = a_race->faceRelatedData[a_sex];
            return frd && frd->presetNPCs && !frd->presetNPCs->empty();
        }

        // A preset with a complexion texture is drawn older or rougher than a
        // young adult: vanilla's are the age-40 and age-50 wrinkle maps,
        // weathered skin (which comes with a gash and bloodshot eyes) and
        // freckles. Telling them apart by the record, not by editor ID, keeps
        // this working for any race a mod adds.
        bool IsYoungFace(const RE::TESNPC* a_preset) {
            return a_preset && !(a_preset->headRelatedData && a_preset->headRelatedData->faceDetails);
        }

        // The first young face at or after a_start, wrapping round; the preset
        // at a_start when the race has none (its complexion is dropped anyway).
        RE::TESNPC* YoungPreset(RE::TESRace* a_race, int a_sex, std::uint32_t a_start) {
            auto& presets = *a_race->faceRelatedData[a_sex]->presetNPCs;
            const auto n = static_cast<std::uint32_t>(presets.size());
            for (std::uint32_t k = 0; k < n; ++k) {
                if (auto* p = presets[(a_start + k) % n]; IsYoungFace(p)) {
                    return p;
                }
            }
            return presets[a_start % n];
        }

        RE::TESRace* Unvampire(RE::TESRace* a_race) {
            if (a_race && a_race->armorParentRace && a_race->armorParentRace != a_race) {
                return a_race->armorParentRace;
            }
            return a_race;
        }

        // The race a child grows into. The parents are asked first, because the
        // child's race was taken from one of them; the one whose race name is
        // part of the child race's name is that parent ("NordRace" in
        // "NordRaceChild"). Failing that, the first parent with a usable adult
        // race, then the player, then any race whose name is the child race's
        // with "Child" taken out.
        RE::TESRace* GrownRaceFor(RE::StaticFunctionTag*, RE::TESRace* a_childRace, RE::Actor* a_mother,
                                  RE::Actor* a_father, std::int32_t a_sex) {
            const int sex = a_sex == 1 ? 1 : 0;
            const auto childId = a_childRace ? Lower(a_childRace->GetFormEditorID()) : std::string();
            std::vector<RE::TESRace*> candidates;
            for (auto* who : { a_mother, a_father, RE::PlayerCharacter::GetSingleton()->As<RE::Actor>() }) {
                if (who) {
                    if (auto* r = Unvampire(who->GetRace()); UsableAdultRace(r, sex)) {
                        candidates.push_back(r);
                    }
                }
            }
            if (!childId.empty()) {
                for (auto* r : candidates) {
                    const auto id = Lower(r->GetFormEditorID());
                    if (!id.empty() && childId.find(id) != std::string::npos) {
                        return r;
                    }
                }
                auto stripped = childId;
                if (auto at = stripped.find("child"); at != std::string::npos) {
                    stripped.erase(at, 5);
                    for (auto* r : RE::TESDataHandler::GetSingleton()->GetFormArray<RE::TESRace>()) {
                        if (UsableAdultRace(r, sex) && Lower(r->GetFormEditorID()) == stripped) {
                            return r;
                        }
                    }
                }
            }
            return candidates.empty() ? nullptr : candidates.front();
        }

        // Reads the child, decides the adult, and returns the plan - or "" with
        // the reason in the SKSE log. Nothing is changed here.
        RE::BSFixedString PlanGrownLook(RE::StaticFunctionTag*, RE::Actor* a_child, RE::TESRace* a_race,
                                        std::int32_t a_sex, std::int32_t a_seed) {
            const int sex = a_sex == 1 ? 1 : 0;
            if (!a_child || !UsableAdultRace(a_race, sex)) {
                SKSE::log::warn("GrowUp: no child or no usable adult race.");
                return "";
            }
            auto* base = a_child->GetActorBase();
            auto* root = base ? base->GetRootFaceNPC() : nullptr;
            if (!root) {
                root = base;
            }
            ChildLook look;
            ReadFaceGenFile(root, look);
            ReadRecord(root, look);

            auto& presets = *a_race->faceRelatedData[sex]->presetNPCs;
            const auto pick = static_cast<std::uint32_t>(a_seed < 0 ? -a_seed : a_seed) % presets.size();
            auto* preset = YoungPreset(a_race, sex, pick);
            if (!preset) {
                SKSE::log::warn("GrowUp: preset {} of {} is empty.", pick, a_race->GetFormEditorID());
                return "";
            }
            auto* eyes = MatchEyes(a_race, sex, look.eyeStem);
            auto* hair = look.haveHair ? NearestHairColour(a_race, sex, look.hair) : nullptr;

            auto plan = fmt::format("race={};sex={};preset={};eyes={};hair={};skin={},{},{};src={};childEyes={};"
                                    "childHair={:.3f},{:.3f},{:.3f}",
                                    FormKey(a_race), sex, FormKey(preset), FormKey(eyes), FormKey(hair),
                                    look.skin.red, look.skin.green, look.skin.blue, look.source, look.eyeStem,
                                    look.hair.red, look.hair.green, look.hair.blue);
            SKSE::log::info("GrowUp: {} -> {}", a_child->GetDisplayFullName(), plan);
            return plan;
        }

        // THE HAIR STYLE, DECIDED ONCE AND KEPT IN THE PLAN, so installing
        // another hair mod later does not restyle every grown adult. A plan
        // whose style is still installed comes back unchanged. One with none
        // yet, or whose mod has gone, gets a pick seeded by the slot and the
        // face, and an empty one when no hair mod has a style for this race and
        // sex - looked at again next load, in case one is installed by then.
        RE::BSFixedString WithHairStyle(RE::StaticFunctionTag*, RE::TESNPC* a_slot, RE::BSFixedString a_plan) {
            const std::string_view text = a_plan.c_str();
            if (!a_slot || text.empty()) {
                return a_plan;
            }
            auto plan = ParsePlan(text);
            if (auto it = plan.find("hairStyle"); it != plan.end()) {
                if (auto* f = FromKey(it->second); f && f->As<RE::BGSHeadPart>()) {
                    return a_plan;
                }
            }
            auto* race = FromKey(plan["race"]) ? FromKey(plan["race"])->As<RE::TESRace>() : nullptr;
            if (!race) {
                return a_plan;
            }
            const int sex = plan["sex"] == "1" ? 1 : 0;
            auto* style = PickHairStyle(race, sex, StableHash(FormKey(a_slot) + "|" + plan["preset"]));

            std::string out;
            std::string_view rest = text;
            while (!rest.empty()) {
                auto semi = rest.find(';');
                auto pair = rest.substr(0, semi);
                if (!pair.empty() && pair.rfind("hairStyle=", 0) != 0) {
                    if (!out.empty()) {
                        out += ';';
                    }
                    out += pair;
                }
                if (semi == std::string_view::npos) {
                    break;
                }
                rest.remove_prefix(semi + 1);
            }
            out += ";hairStyle=" + FormKey(style);
            // TEST LOGGING
            SKSE::log::info("GrowUp: {:08X} wears the hair style {}.", a_slot->GetFormID(),
                            style ? FormKey(style) : std::string("of its face preset (no hair mod has one)"));
            return out;
        }

        // Arrays this plugin allocated, so a re-apply frees its own and never
        // one the record loader owns.
        std::unordered_set<RE::BGSHeadPart**> g_ownedParts;

        using TintLayers = RE::BSTArray<RE::TESNPC::Layer*>;
        std::unordered_set<TintLayers*> g_ownedTints;

        using TintType = RE::TESRace::FaceRelatedData::TintAsset::TintLayer::SkinTone;

        // What a tint index paints, by the race's own list of tint masks.
        TintType TintTypeOf(RE::TESRace* a_race, int a_sex, std::uint16_t a_index) {
            auto* frd = a_race->faceRelatedData[a_sex];
            if (frd && frd->tintMasks) {
                for (auto* asset : *frd->tintMasks) {
                    if (asset && asset->texture.index == a_index) {
                        return asset->texture.skinTone.get();
                    }
                }
            }
            return TintType::kNone;
        }

        std::optional<std::uint16_t> SkinToneIndex(RE::TESRace* a_race, int a_sex) {
            auto* frd = a_race->faceRelatedData[a_sex];
            if (frd && frd->tintMasks) {
                for (auto* asset : *frd->tintMasks) {
                    if (asset && asset->texture.skinTone.get() == TintType::kSkinTone) {
                        return asset->texture.index;
                    }
                }
            }
            return std::nullopt;
        }

        // The face's paint: the preset's lips, cheeks and eye shadows, but its
        // skin-tone layer carries the child's skin, the colour the body is
        // tinted with. A head built at runtime is coloured from these layers
        // and the body from bodyTintColor; vanilla keeps the two equal, and a
        // slot with no layers at all got the race's default face over the
        // child's body. Laugh lines, war paint and dirt are not carried over.
        void ApplyTints(RE::TESNPC* a_slot, RE::TESRace* a_race, int a_sex, const RE::TESNPC* a_preset) {
            if (g_ownedTints.contains(a_slot->tintLayers)) {
                for (auto* layer : *a_slot->tintLayers) {
                    RE::free(layer);
                }
                a_slot->tintLayers->~TintLayers();
                RE::free(a_slot->tintLayers);
                g_ownedTints.erase(a_slot->tintLayers);
            }
            auto* arr = new (RE::malloc<TintLayers>()) TintLayers();
            a_slot->tintLayers = arr;
            g_ownedTints.insert(arr);

            auto add = [&](const RE::TESNPC::Layer& a_from) {
                auto* layer = RE::calloc<RE::TESNPC::Layer>(1);
                *layer = a_from;
                arr->push_back(layer);
            };
            const auto skin = a_slot->bodyTintColor;
            bool haveSkin = false;
            if (a_preset->tintLayers) {
                for (auto* from : *a_preset->tintLayers) {
                    if (!from) {
                        continue;
                    }
                    switch (TintTypeOf(a_race, a_sex, from->tintIndex)) {
                        case TintType::kLaughLines:
                        case TintType::kPaint:
                        case TintType::kDirt:
                            continue;
                        case TintType::kSkinTone: {
                            auto layer = *from;
                            layer.tintColor = RE::Color(skin.red, skin.green, skin.blue, 0);
                            layer.interpolationValue = 100;
                            add(layer);
                            haveSkin = true;
                            continue;
                        }
                        default:
                            add(*from);
                    }
                }
            }
            if (!haveSkin) {
                if (auto index = SkinToneIndex(a_race, a_sex)) {
                    RE::TESNPC::Layer layer{};
                    layer.tintColor = RE::Color(skin.red, skin.green, skin.blue, 0);
                    layer.tintIndex = *index;
                    layer.preset = 0;
                    layer.interpolationValue = 100;
                    add(layer);
                    haveSkin = true;
                }
            }
            SKSE::log::info("GrowUp: {} tint layer(s), skin tone {},{},{}{}.", arr->size(), skin.red, skin.green,
                            skin.blue, haveSkin ? "" : " (the race has no skin-tone mask)");
        }

        // Each slot's race and sex as the game first loaded it, before any plan
        // changed them: what distributors dressed it as. Records are not
        // reloaded between saves, so this is taken once per session.
        std::unordered_map<RE::FormID, std::pair<RE::TESRace*, bool>> g_startedAs;

        bool ApplyPlan(RE::TESNPC* a_slot, const std::string& a_plan) {
            if (!a_slot || a_plan.empty()) {
                return false;
            }
            auto plan = ParsePlan(a_plan.c_str());
            auto* race = FromKey(plan["race"]) ? FromKey(plan["race"])->As<RE::TESRace>() : nullptr;
            auto* preset = FromKey(plan["preset"]) ? FromKey(plan["preset"])->As<RE::TESNPC>() : nullptr;
            auto* eyes = FromKey(plan["eyes"]) ? FromKey(plan["eyes"])->As<RE::BGSHeadPart>() : nullptr;
            auto* hair = FromKey(plan["hair"]) ? FromKey(plan["hair"])->As<RE::BGSColorForm>() : nullptr;
            auto* style = FromKey(plan["hairStyle"]) ? FromKey(plan["hairStyle"])->As<RE::BGSHeadPart>() : nullptr;
            if (style && style->type.get() != RE::BGSHeadPart::HeadPartType::kHair) {
                style = nullptr;
            }
            const int sex = plan["sex"] == "1" ? 1 : 0;
            if (!race || !preset) {
                SKSE::log::warn("GrowUp: plan names a race or preset that is not loaded: {}", a_plan.c_str());
                return false;
            }
            // A plan made before aged presets were passed over names one; take
            // the next young face of the same race instead, the same way each load.
            if (!IsYoungFace(preset) && UsableAdultRace(race, sex)) {
                auto& presets = *race->faceRelatedData[sex]->presetNPCs;
                std::uint32_t at = 0;
                for (std::uint32_t i = 0; i < presets.size(); ++i) {
                    if (presets[i] == preset) {
                        at = i;
                        break;
                    }
                }
                if (auto* young = YoungPreset(race, sex, at); young && young != preset) {
                    SKSE::log::info("GrowUp: preset {} has an aged or weathered face; using {} instead.",
                                    FormKey(preset), FormKey(young));
                    preset = young;
                }
            }

            // HANDED OUT FOR A MAN WHO IS NOT THERE.
            //
            // Distributors like SPID dress every record once at startup, by its
            // race and sex - and every slot starts as a male Nord. Racial Skin
            // Variance gave each slot a male Nord body skin and a male Nord head
            // texture, so a grown daughter wore both. When the plan is not what
            // the slot was at startup, she gets her race's own skin, and RSV is
            // told to leave her alone (it resets its own head textures when it
            // finds RSVignore). Looked up by name, so nothing depends on RSV.
            RE::TESRace* startRace = nullptr;
            bool         startFemale = false;
            {
                auto [it, fresh] = g_startedAs.try_emplace(
                    a_slot->GetFormID(), a_slot->race,
                    a_slot->actorData.actorBaseFlags.all(RE::ACTOR_BASE_DATA::Flag::kFemale));
                startRace = it->second.first;
                startFemale = it->second.second;
            }
            if (race != startRace || (sex == 1) != startFemale) {
                if (a_slot->skin) {
                    // TEST LOGGING
                    SKSE::log::info("GrowUp: {:08X} drops the skin {} it was given at startup.", a_slot->GetFormID(),
                                    FormKey(a_slot->skin));
                }
                a_slot->skin = nullptr;
                if (auto* ignore = RE::TESForm::LookupByEditorID<RE::BGSKeyword>("RSVignore");
                    ignore && !a_slot->HasKeyword(ignore)) {
                    a_slot->AddKeyword(ignore);
                    // TEST LOGGING
                    SKSE::log::info("GrowUp: {:08X} marked RSVignore.", a_slot->GetFormID());
                }
            }

            a_slot->race = race;
            a_slot->originalRace = race;
            if (sex == 1) {
                a_slot->actorData.actorBaseFlags.set(RE::ACTOR_BASE_DATA::Flag::kFemale);
            } else {
                a_slot->actorData.actorBaseFlags.reset(RE::ACTOR_BASE_DATA::Flag::kFemale);
            }

            // Head parts: the preset's, with the eyes swapped for the child's.
            std::vector<RE::BGSHeadPart*> parts;
            for (std::int8_t i = 0; preset->headParts && i < preset->numHeadParts; ++i) {
                auto* hp = preset->headParts[i];
                if (!hp) {
                    continue;
                }
                if (eyes && hp->type == RE::BGSHeadPart::HeadPartType::kEyes) {
                    continue;
                }
                // A child does not come out of growing up with a scar.
                if (hp->type == RE::BGSHeadPart::HeadPartType::kScar) {
                    continue;
                }
                // The preset's vanilla hair gives way to one from a hair mod.
                if (style && hp->type == RE::BGSHeadPart::HeadPartType::kHair) {
                    continue;
                }
                parts.push_back(hp);
            }
            if (eyes) {
                parts.push_back(eyes);
            }
            if (style) {
                parts.push_back(style);
            }
            if (g_ownedParts.erase(a_slot->headParts) > 0) {
                RE::free(a_slot->headParts);
            }
            a_slot->headParts = nullptr;
            a_slot->numHeadParts = 0;
            if (!parts.empty()) {
                auto* arr = RE::calloc<RE::BGSHeadPart*>(parts.size());
                std::copy(parts.begin(), parts.end(), arr);
                a_slot->headParts = arr;
                a_slot->numHeadParts = static_cast<std::int8_t>(parts.size());
                g_ownedParts.insert(arr);
            }

            // Face shape: the preset's sliders, exactly.
            if (!a_slot->faceData) {
                a_slot->faceData = RE::calloc<RE::TESNPC::FaceData>(1);
            }
            if (preset->faceData) {
                *a_slot->faceData = *preset->faceData;
            }

            if (!a_slot->headRelatedData) {
                a_slot->headRelatedData = new RE::TESNPC::HeadRelatedData();
            }
            a_slot->headRelatedData->hairColor = hair ? hair :
                                                 (preset->headRelatedData ? preset->headRelatedData->hairColor : nullptr);
            // Never the preset's complexion: in vanilla those are the age-40 and
            // age-50 wrinkle maps, weathered skin and freckles a child never had.
            a_slot->headRelatedData->faceDetails = nullptr;

            // Skin: the child's own tone.
            if (auto it = plan.find("skin"); it != plan.end()) {
                int r = 0, g = 0, b = 0;
                if (std::sscanf(it->second.c_str(), "%d,%d,%d", &r, &g, &b) == 3) {
                    a_slot->bodyTintColor = RE::Color(static_cast<std::uint8_t>(r), static_cast<std::uint8_t>(g),
                                                      static_cast<std::uint8_t>(b), 0);
                }
            }
            ApplyTints(a_slot, race, sex, preset);
            a_slot->height = preset->height > 0.0f ? preset->height : 1.0f;
            // Build: the parents' average, which the script writes into the
            // plan; never the preset's, which runs from 0 to 100 at random.
            a_slot->weight = 50.0f;
            if (auto it = plan.find("weight"); it != plan.end()) {
                float w = 50.0f;
                if (std::sscanf(it->second.c_str(), "%f", &w) == 1) {
                    a_slot->weight = std::clamp(w, 0.0f, 100.0f);
                }
            }
            if (auto* voice = race->defaultVoiceTypes[sex]) {
                a_slot->voiceType = voice;
            }
            a_slot->faceNPC = nullptr;
            SKSE::log::info("GrowUp: applied to {:08X}: {} head parts, race {}, {}.", a_slot->GetFormID(),
                            parts.size(), race->GetFormEditorID(), sex == 1 ? "female" : "male");
            return true;
        }

        // Brings a placed adult in line with its record: the race the record now
        // says, and a fresh head if one is already drawn.
        // THE LOOK EACH SLOT WEARS IN THIS SAVE, kept in the co-save.
        //
        // Skyrim does not save a record's appearance, and the script re-applies
        // it only once Papyrus runs after a load - by then the adult has been
        // drawn from the bare slot record, which is male, and a grown daughter
        // was a man for a few seconds. The co-save is read while the save
        // loads, before anything is drawn, so the record is right first time.
        std::mutex g_planLock;
        std::unordered_map<RE::FormID, std::string> g_applied;  // slot -> plan it wears
        std::unordered_set<RE::FormID> g_redraw;                // slots changed since last drawn

        bool ApplyGrownLook(RE::StaticFunctionTag*, RE::TESNPC* a_slot, RE::BSFixedString a_plan) {
            if (!a_slot || a_plan.empty()) {
                return false;
            }
            const std::string plan(a_plan.c_str());
            {
                std::scoped_lock lock(g_planLock);
                if (auto it = g_applied.find(a_slot->GetFormID()); it != g_applied.end() && it->second == plan) {
                    return true;  // already worn since the load; nothing to redraw
                }
            }
            if (!ApplyPlan(a_slot, plan)) {
                return false;
            }
            std::scoped_lock lock(g_planLock);
            g_applied[a_slot->GetFormID()] = plan;
            g_redraw.insert(a_slot->GetFormID());
            return true;
        }

        constexpr std::uint32_t kSaveId = 'SNKN';
        constexpr std::uint32_t kGrownRecord = 'GROW';
        constexpr std::uint32_t kGrownVersion = 1;

        bool WriteString(SKSE::SerializationInterface* a_intfc, const std::string& a_text) {
            const auto len = static_cast<std::uint32_t>(a_text.size());
            return a_intfc->WriteRecordData(len) && (len == 0 || a_intfc->WriteRecordData(a_text.data(), len));
        }

        bool ReadString(SKSE::SerializationInterface* a_intfc, std::string& a_text) {
            std::uint32_t len = 0;
            if (!a_intfc->ReadRecordData(len) || len > 0x10000) {
                return false;
            }
            a_text.resize(len);
            return len == 0 || a_intfc->ReadRecordData(a_text.data(), len) == len;
        }

        void OnSave(SKSE::SerializationInterface* a_intfc) {
            SaveCopy::Save(a_intfc);
            std::scoped_lock lock(g_planLock);
            if (!a_intfc->OpenRecord(kGrownRecord, kGrownVersion)) {
                SKSE::log::warn("GrowUp: could not open the co-save record.");
                return;
            }
            a_intfc->WriteRecordData(static_cast<std::uint32_t>(g_applied.size()));
            for (const auto& [id, plan] : g_applied) {
                auto* slot = RE::TESForm::LookupByID(id);
                WriteString(a_intfc, FormKey(slot));  // by plugin, so a changed load order still finds it
                WriteString(a_intfc, plan);
            }
        }

        void OnLoad(SKSE::SerializationInterface* a_intfc) {
            std::uint32_t type = 0, version = 0, length = 0;
            int applied = 0;
            while (a_intfc->GetNextRecordInfo(type, version, length)) {
                if (type == SaveCopy::kRecord) {
                    SaveCopy::Load(a_intfc, version, length);
                    continue;
                }
                if (type != kGrownRecord || version != kGrownVersion) {
                    continue;
                }
                std::uint32_t count = 0;
                a_intfc->ReadRecordData(count);
                for (std::uint32_t i = 0; i < count; ++i) {
                    std::string key, plan;
                    if (!ReadString(a_intfc, key) || !ReadString(a_intfc, plan)) {
                        SKSE::log::warn("GrowUp: the co-save record is cut short.");
                        break;
                    }
                    auto* slot = FromKey(key) ? FromKey(key)->As<RE::TESNPC>() : nullptr;
                    if (slot && ApplyPlan(slot, plan)) {
                        std::scoped_lock lock(g_planLock);
                        g_applied[slot->GetFormID()] = plan;
                        // The adult may already be drawn from the bare slot:
                        // the co-save is read after the cell has started
                        // loading, not before. RedrawAfterLoad redraws those.
                        g_redraw.insert(slot->GetFormID());
                        ++applied;
                    } else {
                        SKSE::log::warn("GrowUp: could not wear the saved look of slot {}.", key);
                    }
                }
            }
            SKSE::log::info("GrowUp: {} grown look(s) worn from the co-save.", applied);
        }

        void OnRevert(SKSE::SerializationInterface*) {
            SaveCopy::Revert();
            std::scoped_lock lock(g_planLock);
            g_applied.clear();
            g_redraw.clear();
        }

        // TEST LOGGING (strip once grown faces are confirmed in play): once
        // the head is drawn, says how its skin is coloured and whether it
        // matches the body. A head on the single-colour face shader is set to
        // the body's tint when it is not already; any other shader is only
        // reported, since its colour comes from the tint layers.
        void CheckHeadTint(RE::ObjectRefHandle a_handle, int a_try) {
            std::thread([a_handle, a_try]() {
                std::this_thread::sleep_for(std::chrono::seconds(3));
                SKSE::GetTaskInterface()->AddTask([a_handle, a_try]() {
                    auto ref = a_handle.get();
                    auto* actor = ref ? ref->As<RE::Actor>() : nullptr;
                    if (!actor) {
                        return;
                    }
                    auto* head = actor->Is3DLoaded() ?
                                     actor->GetHeadPartObject(RE::BGSHeadPart::HeadPartType::kFace) : nullptr;
                    auto* geom = head ? head->AsGeometry() : nullptr;
                    if (!geom) {
                        if (a_try < 5) {
                            CheckHeadTint(a_handle, a_try + 1);
                        } else {
                            SKSE::log::info("GrowUp: {} has no head drawn to check.", actor->GetDisplayFullName());
                        }
                        return;
                    }
                    auto* npc = actor->GetActorBase();
                    const auto body = npc ? npc->bodyTintColor : RE::Color();
                    auto* prop = netimmerse_cast<RE::BSLightingShaderProperty*>(
                        geom->GetGeometryRuntimeData().shaderProperty.get());
                    auto* mat = prop ? static_cast<RE::BSLightingShaderMaterialBase*>(prop->material) : nullptr;
                    if (!mat) {
                        SKSE::log::info("GrowUp: {}'s head has no lighting material.", actor->GetDisplayFullName());
                        return;
                    }
                    const auto feature = mat->GetFeature();
                    if (feature == RE::BSShaderMaterial::Feature::kFaceGenRGBTint) {
                        auto* tint = static_cast<RE::BSLightingShaderMaterialFacegenTint*>(mat);
                        const RE::NiColor want(body.red / 255.0f, body.green / 255.0f, body.blue / 255.0f);
                        SKSE::log::info("GrowUp: {}'s head uses the single-colour face shader, tint {:.3f},{:.3f},{:.3f};"
                                        " body {},{},{}.", actor->GetDisplayFullName(), tint->tintColor.red,
                                        tint->tintColor.green, tint->tintColor.blue, body.red, body.green, body.blue);
                        if (std::abs(tint->tintColor.red - want.red) > 0.01f ||
                            std::abs(tint->tintColor.green - want.green) > 0.01f ||
                            std::abs(tint->tintColor.blue - want.blue) > 0.01f) {
                            tint->tintColor = want;
                            SKSE::log::info("GrowUp: set {}'s head tint to the body's.", actor->GetDisplayFullName());
                        }
                    } else {
                        SKSE::log::info("GrowUp: {}'s head uses shader feature {}; body tint {},{},{}.",
                                        actor->GetDisplayFullName(), static_cast<int>(feature), body.red, body.green,
                                        body.blue);
                    }
                });
            }).detach();
        }

        bool RefreshGrownBody(RE::StaticFunctionTag*, RE::Actor* a_adult) {
            if (!a_adult) {
                return false;
            }
            auto* npc = a_adult->GetActorBase();
            auto* race = npc ? npc->race : nullptr;
            if (!race) {
                return false;
            }
            // Redrawn only when the look changed since it was last drawn: a look
            // worn from the co-save was right before the adult appeared.
            bool changed = false;
            {
                std::scoped_lock lock(g_planLock);
                changed = g_redraw.erase(npc->GetFormID()) > 0;
            }
            auto handle = a_adult->CreateRefHandle();
            SKSE::GetTaskInterface()->AddTask([handle, race, changed]() {
                auto ref = handle.get();
                auto* actor = ref ? ref->As<RE::Actor>() : nullptr;
                if (!actor) {
                    return;
                }
                bool redraw = changed;
                if (actor->GetRace() != race) {
                    if (actor->Is3DLoaded()) {
                        actor->SwitchRace(race, false);
                    } else {
                        actor->GetActorRuntimeData().race = race;
                    }
                    redraw = true;
                }
                if (redraw && actor->Is3DLoaded()) {
                    actor->DoReset3D(true);
                }
            });
            if (changed) {
                CheckHeadTint(handle, 0);
            }
            return true;
        }
    }

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("GrownRaceFor", kScript, GrownRaceFor);
        a_vm->RegisterFunction("PlanGrownLook", kScript, PlanGrownLook);
        a_vm->RegisterFunction("WithHairStyle", kScript, WithHairStyle);
        a_vm->RegisterFunction("ApplyGrownLook", kScript, ApplyGrownLook);
        a_vm->RegisterFunction("RefreshGrownBody", kScript, RefreshGrownBody);
        SKSE::log::info("Registered {}.GrownRaceFor, PlanGrownLook, WithHairStyle, ApplyGrownLook, RefreshGrownBody",
                        kScript);
        return true;
    }

    void RedrawAfterLoad() {
        // A GROWN DAUGHTER STAYED A MAN. The co-save put her look on the slot,
        // but she had been drawn from the bare slot first, and the script's
        // pass after the load saw the look already worn and skipped the redraw.
        // Every grown adult on screen once the load finishes is redrawn here;
        // one whose body is still loading stays marked for the script's pass.
        SKSE::GetTaskInterface()->AddTask([]() {
            auto* lists = RE::ProcessLists::GetSingleton();
            if (!lists) {
                return;
            }
            int redrawn = 0;
            for (auto& handle : lists->highActorHandles) {
                auto actor = handle.get();
                auto* npc = actor ? actor->GetActorBase() : nullptr;
                if (!npc || !actor->Is3DLoaded()) {
                    continue;
                }
                {
                    std::scoped_lock lock(g_planLock);
                    if (g_redraw.erase(npc->GetFormID()) == 0) {
                        continue;
                    }
                }
                if (npc->race && actor->GetRace() != npc->race) {
                    actor->SwitchRace(npc->race, false);
                }
                actor->DoReset3D(true);
                ++redrawn;
                // TEST LOGGING
                SKSE::log::info("GrowUp: redrew {} after the load ({:08X}).", actor->GetDisplayFullName(),
                                npc->GetFormID());
            }
            SKSE::log::info("GrowUp: {} grown adult(s) on screen redrawn after the load.", redrawn);
        });
    }

    void RegisterSerialization() {
        auto* intfc = SKSE::GetSerializationInterface();
        intfc->SetUniqueID(kSaveId);
        intfc->SetSaveCallback(OnSave);
        intfc->SetLoadCallback(OnLoad);
        intfc->SetRevertCallback(OnRevert);
        SKSE::log::info("GrowUp: co-save handlers registered.");
    }
}
