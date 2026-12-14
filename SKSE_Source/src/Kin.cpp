#include "Kin.h"

#include "PCH.h"

#include "Store.h"

#include <filesystem>
#include <map>
#include <mutex>
#include <set>
#include <nlohmann/json.hpp>

namespace Kinship::Kin {

    namespace {

        constexpr auto kScript = "SNKin_Native";
        constexpr int  kMaxUp = 4;             // up to great-great-grandparents
        constexpr std::size_t kMaxEach = 10;   // a bio is not a census
        constexpr std::int32_t kPlayer = 0x14;

        // Base records (TESNPC form ids). Written once at kDataLoaded, read
        // only afterwards.
        std::map<RE::FormID, std::vector<RE::FormID>> g_parentsOf;
        std::map<RE::FormID, std::vector<RE::FormID>> g_childrenOf;

        // One line of a bio: `name` is your `is`, `how`.
        struct Entry {
            std::string name;
            std::string is;
            std::string how;
        };

        // Built from the store, again whenever its file changes. Asked from
        // prompt renders, so ITS OWN COPY of the record, like the read API's.
        std::mutex                              g_lock;
        std::string                             g_path;
        std::filesystem::file_time_type         g_stamp{};
        std::map<RE::FormID, std::vector<Entry>> g_byNpc;     // anyone's base -> the player's children
        std::map<int, std::vector<Entry>>       g_byChild;   // a child's roster index -> their relatives
        std::map<RE::FormID, Relative>          g_watch;     // a relative's base -> the nearest child they are kin to

        bool IsParentChild(const RE::BGSAssociationType* a_type) {
            if (!a_type || !a_type->flags.all(RE::BGSAssociationType::FLAGS::kFamily)) {
                return false;
            }
            using M = RE::BGSAssociationType::Members;
            using S = RE::BGSAssociationType::Sexes;
            const auto& l = a_type->associationLabels;
            return l[M::kParent][S::kMale] != l[M::kChild][S::kMale] ||
                   l[M::kParent][S::kFemale] != l[M::kChild][S::kFemale];
        }

        const std::vector<RE::FormID>& Of(const std::map<RE::FormID, std::vector<RE::FormID>>& a_map, RE::FormID a_npc) {
            static const std::vector<RE::FormID> none;
            const auto it = a_map.find(a_npc);
            return it == a_map.end() ? none : it->second;
        }

        std::string NameOf(RE::FormID a_npc) {
            auto*       npc = RE::TESForm::LookupByID<RE::TESNPC>(a_npc);
            const char* name = npc ? npc->GetName() : nullptr;
            return name && *name ? name : "";
        }

        // 1 female, 0 male.
        int SexOf(RE::FormID a_npc) {
            auto* npc = RE::TESForm::LookupByID<RE::TESNPC>(a_npc);
            return !npc ? -1 : npc->GetSex() == RE::SEX::kFemale ? 1 : 0;
        }

        bool Died(RE::FormID a_npc) {
            auto* npc = RE::TESForm::LookupByID<RE::TESNPC>(a_npc);
            auto* body = npc ? npc->GetUniqueActor() : nullptr;
            return body && body->IsDead();
        }

        std::string Sexed(int a_sex, const char* a_f, const char* a_m, const char* a_x) {
            return a_sex == 1 ? a_f : a_sex == 0 ? a_m : a_x;
        }

        std::string Greats(int a_n) {
            std::string out;
            for (int i = 0; i < a_n; ++i) {
                out += "great-";
            }
            return out;
        }

        std::string StageWord(int a_stage) {
            static constexpr const char* kWords[]{ "newborn", "infant", "toddler", "child", "adolescent" };
            return a_stage >= 0 && a_stage < 5 ? kWords[a_stage] : "";
        }

        template <class K>
        void Add(std::map<K, std::vector<Entry>>& a_map, K a_key, Entry a_entry) {
            auto& list = a_map[a_key];
            if (a_entry.name.empty() || list.size() >= kMaxEach) {
                return;
            }
            // The closest tie wins: they are added nearest first.
            for (const auto& e : list) {
                if (e.name == a_entry.name) {
                    return;
                }
            }
            list.push_back(std::move(a_entry));
        }

        // Under g_lock.
        void Rebuild(const std::vector<Store::Child>& a_children) {
            g_byNpc.clear();
            g_byChild.clear();
            g_watch.clear();
            auto*       player = RE::PlayerCharacter::GetSingleton();
            auto*       playerBase = player ? player->GetActorBase() : nullptr;
            const auto  playerNpc = playerBase ? playerBase->GetFormID() : 0;
            const char* playerName = player ? player->GetName() : nullptr;
            const std::string me = playerName ? playerName : "";

            for (const auto& c : a_children) {
                if (c.hidden || c.needsName || c.name.empty()) {
                    continue;
                }
                // The other parent: whichever is not the player, by id or by
                // name (records from before the ids were kept).
                const bool playerIsMother = c.motherId == kPlayer ||
                                            (c.motherId == 0 && !me.empty() && _stricmp(c.motherName.c_str(), me.c_str()) == 0);
                const auto otherId = playerIsMother ? c.fatherId : c.motherId;
                const auto you = playerIsMother ? (c.motherName.empty() ? me : c.motherName) :
                                                  (c.fatherName.empty() ? me : c.fatherName);
                if (otherId == 0 || otherId == kPlayer) {
                    continue;
                }
                auto* other = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(otherId));
                auto* otherBase = other ? other->GetActorBase() : nullptr;
                if (!otherBase) {
                    continue;
                }
                const auto  p = otherBase->GetFormID();
                const char* pn = other->GetName();
                const std::string pName = pn && *pn ? pn : NameOf(p);
                const int   pSex = SexOf(p);
                const int   cSex = c.gender == "daughter" ? 1 : c.gender == "son" ? 0 : -1;
                const auto  childWord = Sexed(cSex, "daughter", "son", "child");
                // PER PARENT (1.12.1). The other parent's family is the
                // child's family whichever way that parent came to them; only
                // the wording of how they came changes.
                const bool otherBore = (playerIsMother ? c.fatherKind : c.motherKind) == 1;
                const bool playerBore = (playerIsMother ? c.motherKind : c.fatherKind) == 1;
                const auto  stage = StageWord(c.stage);
                const auto  still = stage.empty() ? "" : ", still " + std::string(stage[0] == 'a' || stage[0] == 'i' ? "an " : "a ") + stage;
                // What the child is to someone who is `a_pIs` to their other parent.
                const auto  through = [&](const std::string& a_pIs) {
                    const auto lead = "the " + childWord + " your " + a_pIs + " " + pName;
                    if (!otherBore) {
                        return lead + " took in with " + you + still;
                    }
                    if (!playerBore) {
                        return lead + " had, whom " + you + " took in" + still;
                    }
                    return lead + " had with " + you + still;
                };

                // SIBLINGS FIRST: the other parent's parents' other children.
                // A record can point the wrong way - Skyrim.esm lists Clinton
                // Lylvieve, Michel's son and Julienne's brother, as Azzada's
                // parent, which walked upwards made him Julienne's
                // grandfather. Someone who is a brother or sister is never also
                // an ancestor.
                std::vector<RE::FormID> sibs;
                for (const auto par : Of(g_parentsOf, p)) {
                    for (const auto s : Of(g_childrenOf, par)) {
                        if (s != p && s != playerNpc && std::ranges::find(sibs, s) == sibs.end()) {
                            sibs.push_back(s);
                        }
                    }
                }

                // ANCESTORS: the other parent's parents, and theirs.
                std::set<RE::FormID>    seen{ p, playerNpc };
                seen.insert(sibs.begin(), sibs.end());
                std::vector<RE::FormID> gen{ p };
                for (int up = 1; up <= kMaxUp && !gen.empty(); ++up) {
                    std::vector<RE::FormID> next;
                    for (const auto who : gen) {
                        for (const auto x : Of(g_parentsOf, who)) {
                            if (!seen.insert(x).second) {
                                continue;
                            }
                            next.push_back(x);
                            const int  xs = SexOf(x);
                            const auto pIs = up == 1 ? Sexed(pSex, "daughter", "son", "child") :
                                                       Greats(up - 2) + Sexed(pSex, "granddaughter", "grandson", "grandchild");
                            Add(g_byNpc, x, { c.name, Greats(up - 1) + Sexed(cSex, "granddaughter", "grandson", "grandchild"), through(pIs) });
                            const auto toP = up == 1 ? Sexed(xs, "mother", "father", "parent") :
                                                       Greats(up - 2) + Sexed(xs, "grandmother", "grandfather", "grandparent");
                            Add(g_byChild, c.index, { NameOf(x), Greats(up - 1) + Sexed(xs, "grandmother", "grandfather", "grandparent"),
                                                      pName + "'s " + toP + (Died(x) ? ", who has died" : "") });
                            g_watch.try_emplace(x, Relative{ c.index, Greats(up - 1) + Sexed(xs, "grandmother", "grandfather", "grandparent") });
                        }
                    }
                    gen = std::move(next);
                }

                // AUNTS AND UNCLES, and their children, COUSINS.
                for (const auto s : sibs) {
                    const int  ss = SexOf(s);
                    const auto sibWord = Sexed(ss, "sister", "brother", "sibling");
                    Add(g_byNpc, s, { c.name, Sexed(cSex, "niece", "nephew", "niece or nephew"),
                                      through(Sexed(pSex, "sister", "brother", "sibling")) });
                    Add(g_byChild, c.index, { NameOf(s), Sexed(ss, "aunt", "uncle", "aunt or uncle"),
                                              pName + "'s " + sibWord + (Died(s) ? ", who has died" : "") });
                    g_watch.try_emplace(s, Relative{ c.index, Sexed(ss, "aunt", "uncle", "aunt or uncle") });
                    for (const auto k : Of(g_childrenOf, s)) {
                        if (k == p || k == playerNpc || seen.contains(k) || std::ranges::find(sibs, k) != sibs.end()) {
                            continue;
                        }
                        Add(g_byNpc, k, { c.name, "cousin", through(Sexed(pSex, "aunt", "uncle", "aunt or uncle")) });
                        Add(g_byChild, c.index, { NameOf(k), "cousin",
                                                  "the " + Sexed(SexOf(k), "daughter", "son", "child") + " of " + pName + "'s " +
                                                      sibWord + " " + NameOf(s) + (Died(k) ? ", who has died" : "") });
                        g_watch.try_emplace(k, Relative{ c.index, "cousin" });
                    }
                }
            }
        }

        // Under g_lock.
        void Refresh() {
            const auto      path = Store::Path();
            std::error_code ec;
            const auto      stamp = std::filesystem::last_write_time(path, ec);
            if (ec) {
                g_byNpc.clear();
                g_byChild.clear();
                g_watch.clear();
                g_path.clear();
                return;
            }
            if (path == g_path && stamp == g_stamp) {
                return;
            }
            std::vector<Store::Child>  children;
            std::vector<Store::Person> people;
            int                        schema = 0;
            std::string                error;
            if (!Store::Parse(path, children, people, schema, error)) {
                SKSE::log::warn("Kin: {}", error);
                children.clear();
            }
            Rebuild(children);
            g_path = path;
            g_stamp = stamp;
        }

        // `,"kinCount":N,"kin":[{name,is,how}]` to put inside get_kinship's
        // object, or "" for nobody.
        std::string Fragment(const std::vector<Entry>* a_list) {
            if (!a_list || a_list->empty()) {
                return "";
            }
            auto list = nlohmann::json::array();
            for (const auto& e : *a_list) {
                list.push_back({ { "name", e.name }, { "is", e.is }, { "how", e.how } });
            }
            const auto text = ",\"kinCount\":" + std::to_string(a_list->size()) + ",\"kin\":" +
                              list.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
            return text;
        }

        RE::BSFixedString KinOfChild(RE::StaticFunctionTag*, std::int32_t a_index) {
            return ChildFragment(a_index);
        }

        RE::BSFixedString KinOfActor(RE::StaticFunctionTag*, RE::Actor* a_actor) {
            return ActorFragment(a_actor);
        }
    }

    std::string ChildFragment(int a_index) {
        const std::scoped_lock lock{ g_lock };
        Refresh();
        const auto it = g_byChild.find(a_index);
        return Fragment(it == g_byChild.end() ? nullptr : &it->second);
    }

    std::string ActorFragment(RE::Actor* a_actor) {
        auto* base = a_actor ? a_actor->GetActorBase() : nullptr;
        if (!base || a_actor->IsPlayerRef()) {
            return "";
        }
        const std::scoped_lock lock{ g_lock };
        Refresh();
        const auto it = g_byNpc.find(base->GetFormID());
        return Fragment(it == g_byNpc.end() ? nullptr : &it->second);
    }

    std::map<RE::FormID, Relative> Relatives() {
        const std::scoped_lock lock{ g_lock };
        Refresh();
        return g_watch;
    }

    const std::vector<RE::FormID>& GameParents(RE::FormID a_npc) {
        return Of(g_parentsOf, a_npc);
    }

    const std::vector<RE::FormID>& GameChildren(RE::FormID a_npc) {
        return Of(g_childrenOf, a_npc);
    }

    void Index() {
        auto* data = RE::TESDataHandler::GetSingleton();
        if (!data) {
            return;
        }
        std::size_t pairs = 0;
        for (auto* rel : data->GetFormArray<RE::BGSRelationship>()) {
            if (!rel || !rel->npc1 || !rel->npc2 || !IsParentChild(rel->assocType)) {
                continue;
            }
            // Parent first, as the record's DATA lists them.
            g_childrenOf[rel->npc1->GetFormID()].push_back(rel->npc2->GetFormID());
            g_parentsOf[rel->npc2->GetFormID()].push_back(rel->npc1->GetFormID());
            ++pairs;
        }
        SKSE::log::info("Kin: {} parent and child records read from the plugins", pairs);
    }

    RE::Actor* GameParentOf(RE::Actor* a_child, int a_sex) {
        auto* base = a_child ? a_child->GetActorBase() : nullptr;
        if (!base || (a_sex != 0 && a_sex != 1)) {
            return nullptr;
        }
        RE::Actor* found = nullptr;
        for (const auto par : Of(g_parentsOf, base->GetFormID())) {
            if (SexOf(par) != a_sex) {
                continue;
            }
            auto* npc = RE::TESForm::LookupByID<RE::TESNPC>(par);
            auto* body = npc ? npc->GetUniqueActor() : nullptr;
            if (!body) {
                continue;
            }
            // Two of one sex is a record this cannot read for certain - the
            // same records once made Clinton Lylvieve his sister's grandfather.
            if (found && found != body) {
                return nullptr;
            }
            found = body;
        }
        return found;
    }

    namespace {
        RE::Actor* GameParentOfNative(RE::StaticFunctionTag*, RE::Actor* a_child, std::int32_t a_sex) {
            return GameParentOf(a_child, a_sex);
        }
    }

    bool RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("KinOfChild", kScript, KinOfChild, true);
        a_vm->RegisterFunction("KinOfActor", kScript, KinOfActor, true);
        a_vm->RegisterFunction("GameParentOf", kScript, GameParentOfNative, true);
        SKSE::log::info("Registered {}.KinOfChild, .KinOfActor and .GameParentOf", kScript);
        return true;
    }
}
