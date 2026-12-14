#include "Family.h"

#include "PCH.h"

#include "Kin.h"
#include "Store.h"

#include <algorithm>
#include <cstring>
#include <filesystem>
#include <map>
#include <mutex>
#include <set>
#include <nlohmann/json.hpp>

namespace Kinship::Family {

    namespace {

        // A PERSON IS A NODE: a game record by its base id, or one of
        // Kinship's children by roster index. A child of the player's is never
        // their body's base, because Fertility Mode's children share one base
        // per archetype ("Player's Nord Mage Daughter") and that base's game
        // records would be everyone's.
        using Node = std::uint64_t;
        constexpr Node kKid = 1ull << 32;
        constexpr std::int32_t kPlayerRef = 0x14;

        constexpr int         kMaxUp = 4;       // great-great-grandparents
        constexpr std::size_t kMaxEach = 12;    // per relation
        constexpr std::size_t kMaxAll = 64;

        bool IsKid(Node a_node) { return (a_node & kKid) != 0; }
        int  KidIndex(Node a_node) { return static_cast<int>(a_node & 0xFFFFFFFF); }
        RE::FormID BaseOf(Node a_node) { return static_cast<RE::FormID>(a_node); }

        struct Link {
            Node node;
            int  kind;     // 0 unknown, 1 by birth, 2 adoptive (Kinship's records only)
            bool kinship;  // from Kinship's records
        };

        // KINSHIP'S HALF, rebuilt when the store's file changes.
        std::mutex                              g_lock;
        std::string                             g_path;
        std::filesystem::file_time_type         g_stamp{};
        std::map<int, Store::Child>             g_kids;          // roster index -> record
        std::map<std::uint32_t, int>            g_kidByRef;      // body reference -> roster index
        std::map<Node, std::vector<Link>>       g_kidParents;    // a child -> their recorded parents
        std::map<Node, std::vector<Link>>       g_parentKids;    // a parent -> their recorded children

        Node ParentNode(std::int32_t a_ref) {
            if (a_ref == 0) {
                return 0;
            }
            if (a_ref == kPlayerRef) {
                auto* pc = RE::PlayerCharacter::GetSingleton();
                auto* base = pc ? pc->GetActorBase() : nullptr;
                return base ? base->GetFormID() : 0;
            }
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(a_ref));
            auto* base = actor ? actor->GetActorBase() : nullptr;
            return base ? base->GetFormID() : 0;
        }

        // Under g_lock.
        void Refresh() {
            const auto      path = Store::Path();
            std::error_code ec;
            const auto      stamp = std::filesystem::last_write_time(path, ec);
            if (!ec && path == g_path && stamp == g_stamp) {
                return;
            }
            g_kids.clear();
            g_kidByRef.clear();
            g_kidParents.clear();
            g_parentKids.clear();
            g_path.clear();
            if (ec) {
                return;
            }
            std::vector<Store::Child>  children;
            std::vector<Store::Person> people;
            int                        schema = 0;
            std::string                error;
            if (!Store::Parse(path, children, people, schema, error)) {
                SKSE::log::warn("FamilyOf: {}", error);
                return;
            }
            for (auto& c : children) {
                if (c.hidden || c.needsName) {
                    continue;
                }
                const Node kid = kKid | static_cast<std::uint32_t>(c.index);
                if (c.hasBody) {
                    g_kidByRef[static_cast<std::uint32_t>(c.refId)] = c.index;
                }
                const auto add = [&](std::int32_t a_parent, int a_kind) {
                    if (const auto p = ParentNode(a_parent)) {
                        g_kidParents[kid].push_back({ p, a_kind, true });
                        g_parentKids[p].push_back({ kid, a_kind, true });
                    }
                };
                add(c.motherId, c.motherKind);
                add(c.fatherId, c.fatherKind);
                g_kids.emplace(c.index, std::move(c));
            }
            g_path = path;
            g_stamp = stamp;
        }

        // A child of the player's whose body is a person of their own (an
        // adopted child, an NPC added by hand) keeps that person's game family.
        RE::FormID OwnBase(Node a_node) {
            if (!IsKid(a_node)) {
                return BaseOf(a_node);
            }
            const auto it = g_kids.find(KidIndex(a_node));
            if (it == g_kids.end() || !it->second.hasBody) {
                return 0;
            }
            auto* actor = RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(it->second.refId));
            auto* base = actor ? actor->GetActorBase() : nullptr;
            return base && base->GetUniqueActor() == actor ? base->GetFormID() : 0;
        }

        std::vector<Link> Parents(Node a_node) {
            std::vector<Link> out;
            if (const auto it = g_kidParents.find(a_node); it != g_kidParents.end()) {
                out = it->second;
            }
            if (const auto base = OwnBase(a_node)) {
                for (const auto p : Kin::GameParents(base)) {
                    out.push_back({ p, 0, false });
                }
            }
            return out;
        }

        std::vector<Link> Children(Node a_node) {
            std::vector<Link> out;
            if (const auto it = g_parentKids.find(a_node); it != g_parentKids.end()) {
                out = it->second;
            }
            if (const auto base = OwnBase(a_node)) {
                for (const auto k : Kin::GameChildren(base)) {
                    // One of Kinship's children already listed by their record.
                    bool known = false;
                    for (const auto& l : out) {
                        known = known || (IsKid(l.node) && OwnBase(l.node) == k);
                    }
                    if (!known) {
                        out.push_back({ k, 0, false });
                    }
                }
            }
            return out;
        }

        // 1 female, 0 male, -1 unknown.
        int SexOf(Node a_node) {
            if (IsKid(a_node)) {
                const auto it = g_kids.find(KidIndex(a_node));
                const auto& g = it == g_kids.end() ? std::string() : it->second.gender;
                return g == "daughter" ? 1 : g == "son" ? 0 : -1;
            }
            auto* npc = RE::TESForm::LookupByID<RE::TESNPC>(BaseOf(a_node));
            return !npc ? -1 : npc->GetSex() == RE::SEX::kFemale ? 1 : 0;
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

        bool IsPlayerBase(Node a_node) {
            auto* pc = RE::PlayerCharacter::GetSingleton();
            auto* base = pc ? pc->GetActorBase() : nullptr;
            return !IsKid(a_node) && base && base->GetFormID() == BaseOf(a_node);
        }

        nlohmann::json Describe(Node a_node, const std::string& a_relation, const std::string& a_how, bool a_kinship,
                                int a_kind) {
            nlohmann::json e{ { "relation", a_relation },
                              { "how", a_how },
                              { "source", a_kinship ? "kinship" : "game" },
                              { "adoptive", a_kind == 2 } };
            if (IsKid(a_node)) {
                const auto it = g_kids.find(KidIndex(a_node));
                if (it == g_kids.end()) {
                    return nullptr;
                }
                const auto& c = it->second;
                auto* body = c.hasBody ? RE::TESForm::LookupByID<RE::Actor>(static_cast<RE::FormID>(c.refId)) : nullptr;
                const bool young = c.stage >= 0 ? c.stage < 5 :
                                   body && body->GetRace() ? body->GetRace()->IsChildRace() : true;
                e["id"] = c.hasBody ? static_cast<std::uint32_t>(c.refId) : 0u;
                e["record"] = c.index + 1;
                e["name"] = c.name;
                e["child"] = young;
                e["stage"] = c.stage;
                e["dead"] = c.departed || (body && body->IsDead());
                e["home"] = c.home;
                return e;
            }
            auto* npc = RE::TESForm::LookupByID<RE::TESNPC>(BaseOf(a_node));
            if (!npc) {
                return nullptr;
            }
            RE::Actor* body = IsPlayerBase(a_node) ? RE::PlayerCharacter::GetSingleton() : npc->GetUniqueActor();
            const char* name = body ? body->GetDisplayFullName() : npc->GetName();
            e["id"] = body ? body->GetFormID() : 0u;
            e["record"] = 0;
            e["name"] = name ? name : "";
            e["child"] = npc->race && npc->race->IsChildRace();
            e["stage"] = -1;
            e["dead"] = body && body->IsDead();
            e["home"] = "";
            return e;
        }

        std::string NameOf(Node a_node) {
            auto e = Describe(a_node, "", "", false, 0);
            return e.is_object() ? e["name"].get<std::string>() : std::string();
        }

        // Under g_lock.
        nlohmann::json Build(Node a_self) {
            auto                   out = nlohmann::json::array();
            std::set<Node>         listed{ a_self };
            std::map<std::string, std::size_t> perRelation;

            const auto add = [&](Node a_node, const std::string& a_relation, const std::string& a_how, bool a_kinship,
                                 int a_kind) {
                if (out.size() >= kMaxAll || !listed.insert(a_node).second) {
                    return;
                }
                auto& n = perRelation[a_relation];
                if (n >= kMaxEach) {
                    return;
                }
                auto e = Describe(a_node, a_relation, a_how, a_kinship, a_kind);
                if (e.is_object() && !e["name"].get<std::string>().empty()) {
                    out.push_back(std::move(e));
                    ++n;
                }
            };

            const auto parents = Parents(a_self);
            const auto kids = Children(a_self);

            // SIBLINGS before ancestors, as in the bios: a record that points
            // the wrong way once made a brother his sister's grandfather, and
            // someone who is a sibling is never also an ancestor.
            std::vector<Link> sibs;
            for (const auto& p : parents) {
                for (const auto& s : Children(p.node)) {
                    if (s.node != a_self && std::ranges::find(sibs, s.node, &Link::node) == sibs.end()) {
                        sibs.push_back({ s.node, 0, p.kinship || s.kinship });
                    }
                }
            }
            std::set<Node> notAncestors{ a_self };
            for (const auto& s : sibs) {
                notAncestors.insert(s.node);
            }

            // Parents, then their parents, nearest first.
            for (const auto& p : parents) {
                add(p.node, Sexed(SexOf(p.node), "mother", "father", "parent"), "", p.kinship, p.kind);
            }
            std::vector<std::pair<Node, bool>> gen;
            for (const auto& p : parents) {
                gen.emplace_back(p.node, p.kinship);
            }
            std::set<Node> ancestors;
            for (int up = 2; up <= kMaxUp + 1 && !gen.empty(); ++up) {
                std::vector<std::pair<Node, bool>> next;
                for (const auto& [who, viaKin] : gen) {
                    for (const auto& x : Parents(who)) {
                        if (notAncestors.contains(x.node) || !ancestors.insert(x.node).second) {
                            continue;
                        }
                        const bool k = viaKin || x.kinship;
                        next.emplace_back(x.node, k);
                        const int xs = SexOf(x.node);
                        add(x.node, Greats(up - 2) + Sexed(xs, "grandmother", "grandfather", "grandparent"),
                            NameOf(who) + "'s " + Sexed(xs, "mother", "father", "parent"), k, 0);
                    }
                }
                gen = std::move(next);
            }

            // Children and whoever they were had with.
            for (const auto& c : kids) {
                add(c.node, Sexed(SexOf(c.node), "daughter", "son", "child"), "", c.kinship, c.kind);
            }
            for (const auto& c : kids) {
                for (const auto& other : Parents(c.node)) {
                    if (other.node != a_self) {
                        add(other.node, "co-parent",
                            NameOf(c.node) + "'s " + Sexed(SexOf(other.node), "mother", "father", "other parent"),
                            c.kinship || other.kinship, 0);
                    }
                }
            }
            // Grandchildren and great-grandchildren.
            std::vector<std::pair<Node, bool>> down;
            for (const auto& c : kids) {
                down.emplace_back(c.node, c.kinship);
            }
            for (int d = 2; d <= 3 && !down.empty(); ++d) {
                std::vector<std::pair<Node, bool>> next;
                for (const auto& [who, viaKin] : down) {
                    for (const auto& g : Children(who)) {
                        const bool k = viaKin || g.kinship;
                        next.emplace_back(g.node, k);
                        const int gs = SexOf(g.node);
                        add(g.node, Greats(d - 2) + Sexed(gs, "granddaughter", "grandson", "grandchild"),
                            NameOf(who) + "'s " + Sexed(gs, "daughter", "son", "child"), k, 0);
                    }
                }
                down = std::move(next);
            }

            // Brothers and sisters, and their children.
            for (const auto& s : sibs) {
                add(s.node, Sexed(SexOf(s.node), "sister", "brother", "sibling"), "", s.kinship, 0);
            }
            for (const auto& s : sibs) {
                for (const auto& n : Children(s.node)) {
                    add(n.node, Sexed(SexOf(n.node), "niece", "nephew", "niece or nephew"),
                        NameOf(s.node) + "'s " + Sexed(SexOf(n.node), "daughter", "son", "child"),
                        s.kinship || n.kinship, 0);
                }
            }

            // Aunts and uncles - the parents' brothers and sisters - and their
            // children, cousins.
            for (const auto& p : parents) {
                for (const auto& gp : Parents(p.node)) {
                    for (const auto& au : Children(gp.node)) {
                        if (au.node == p.node || ancestors.contains(au.node) || au.node == a_self) {
                            continue;
                        }
                        const bool k = p.kinship || gp.kinship || au.kinship;
                        const int  as = SexOf(au.node);
                        add(au.node, Sexed(as, "aunt", "uncle", "aunt or uncle"),
                            NameOf(p.node) + "'s " + Sexed(as, "sister", "brother", "sibling"), k, 0);
                        for (const auto& cz : Children(au.node)) {
                            if (cz.node == a_self || notAncestors.contains(cz.node)) {
                                continue;
                            }
                            add(cz.node, "cousin",
                                "the " + Sexed(SexOf(cz.node), "daughter", "son", "child") + " of " + NameOf(au.node),
                                k || cz.kinship, 0);
                        }
                    }
                }
            }
            return out;
        }

        std::uint32_t Write(const nlohmann::json& a_out, char* a_buffer, std::uint32_t a_size) {
            const auto text = a_out.dump(-1, ' ', true, nlohmann::json::error_handler_t::replace);
            const auto need = static_cast<std::uint32_t>(text.size() + 1);
            if (a_buffer && a_size >= need) {
                std::memcpy(a_buffer, text.c_str(), need);
            } else if (a_buffer && a_size > 0) {
                a_buffer[0] = '\0';
            }
            return need;
        }
    }

    std::uint32_t FamilyOf(std::uint32_t a_formId, char* a_out, std::uint32_t a_size) {
        auto out = nlohmann::json::array();
        auto* form = a_formId ? RE::TESForm::LookupByID(static_cast<RE::FormID>(a_formId)) : nullptr;
        if (form) {
            const std::scoped_lock lock{ g_lock };
            Refresh();
            Node self = 0;
            if (const auto it = g_kidByRef.find(a_formId); it != g_kidByRef.end()) {
                self = kKid | static_cast<std::uint32_t>(it->second);
            } else if (auto* actor = form->As<RE::Actor>()) {
                auto* base = actor->GetActorBase();
                self = base ? base->GetFormID() : 0;
            } else if (auto* npc = form->As<RE::TESNPC>()) {
                self = npc->GetFormID();
            }
            if (self) {
                out = Build(self);
            }
        }
        return Write(out, a_out, a_size);
    }
}
