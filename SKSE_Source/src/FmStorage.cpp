#include "FmStorage.h"

#include "PCH.h"

namespace Kinship::FmStorage {

    namespace {

        constexpr auto kScript = "SNKin_Native";
        constexpr auto kStorage = "_JSW_BB_Storage";
        constexpr RE::FormID kHandlerQuest = 0x000D62;

        // The storage script object bound to Fertility Mode's handler quest, or
        // null without Fertility Mode.
        RE::BSTSmartPointer<RE::BSScript::Object> Storage() {
            RE::BSTSmartPointer<RE::BSScript::Object> obj;
            auto* data = RE::TESDataHandler::GetSingleton();
            auto* quest = data ? data->LookupForm<RE::TESQuest>(kHandlerQuest, "Fertility Mode.esm") : nullptr;
            auto* vm = RE::BSScript::Internal::VirtualMachine::GetSingleton();
            if (!quest || !vm) {
                return obj;
            }
            auto* policy = vm->GetObjectHandlePolicy();
            if (!policy) {
                return obj;
            }
            const auto handle = policy->GetHandleForObject(RE::TESQuest::FORMTYPE, quest);
            if (handle == policy->EmptyHandle()) {
                return obj;
            }
            vm->FindBoundObject(handle, kStorage, obj);
            return obj;
        }

        const RE::BSScript::Variable* Property(const RE::BSScript::Object* a_obj, const RE::BSFixedString& a_name) {
            if (!a_obj || a_name.empty()) {
                return nullptr;
            }
            // An auto property's value lives in its hidden variable; GetProperty
            // finds it through the type's property table.
            return a_obj->GetProperty(a_name);
        }

        RE::TESForm* FormOf(const RE::BSScript::Variable& a_var) {
            if (!a_var.IsObject()) {
                return nullptr;
            }
            return a_var.Unpack<RE::TESForm*>();
        }

        // True when the installed storage script has this property at all.
        bool FmHas(RE::StaticFunctionTag*, RE::BSFixedString a_name) {
            const auto obj = Storage();
            return Property(obj.get(), a_name) != nullptr;
        }

        // The forms in an array property. Empty when the property is missing or
        // is not an array of objects.
        std::vector<RE::TESForm*> FmForms(RE::StaticFunctionTag*, RE::BSFixedString a_name) {
            std::vector<RE::TESForm*> out;
            const auto obj = Storage();
            const auto* var = Property(obj.get(), a_name);
            if (!var || !var->IsArray()) {
                return out;
            }
            const auto arr = var->GetArray();
            if (!arr) {
                return out;
            }
            out.reserve(arr->size());
            for (std::uint32_t i = 0; i < arr->size(); ++i) {
                out.push_back(FormOf((*arr)[i]));
            }
            return out;
        }

        // The strings in an array property. An array of forms (FM+'s
        // PlayerChildRace) gives each form's name, so a caller reading race
        // labels gets labels either way. Empty when the property is missing.
        std::vector<std::string> FmStrings(RE::StaticFunctionTag*, RE::BSFixedString a_name) {
            std::vector<std::string> out;
            const auto obj = Storage();
            const auto* var = Property(obj.get(), a_name);
            if (!var || !var->IsArray()) {
                return out;
            }
            const auto arr = var->GetArray();
            if (!arr) {
                return out;
            }
            out.reserve(arr->size());
            for (std::uint32_t i = 0; i < arr->size(); ++i) {
                const auto& v = (*arr)[i];
                if (v.IsString()) {
                    out.emplace_back(v.GetString());
                } else if (auto* form = FormOf(v)) {
                    const char* name = form->GetName();
                    out.emplace_back(name ? name : "");
                } else {
                    out.emplace_back();
                }
            }
            return out;
        }
    }

    void RegisterFunctions(RE::BSScript::IVirtualMachine* a_vm) {
        a_vm->RegisterFunction("FmHas", kScript, FmHas);
        a_vm->RegisterFunction("FmForms", kScript, FmForms);
        a_vm->RegisterFunction("FmStrings", kScript, FmStrings);
        SKSE::log::info("Registered SNKin_Native.FmHas, .FmForms and .FmStrings");
    }
}
