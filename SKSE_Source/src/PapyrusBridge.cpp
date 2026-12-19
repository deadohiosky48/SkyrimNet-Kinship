#include "PapyrusBridge.h"

#include "PCH.h"

#include "Store.h"

#include <chrono>
#include <ctime>
#include <filesystem>

namespace Kinship::PapyrusBridge {

    namespace {
        constexpr auto kScript = "SNKin_Bridge";

        // Papyrus dispatch is asynchronous and its result is not marshalled
        // back in any useful form - the web API has the same limitation, where
        // every call returns 0 whether it succeeded, failed, or was handed a
        // deliberately invalid name. The log is the only ground truth, so this
        // callback exists purely to satisfy the signature.
        class NullCallback : public RE::BSScript::IStackCallbackFunctor {
        public:
            void operator()(RE::BSScript::Variable) override {}
            bool CanSave() const override { return false; }
            void SetObject(const RE::BSTSmartPointer<RE::BSScript::Object>&) override {}
        };

        RE::BSScript::Internal::VirtualMachine* VM() {
            return RE::BSScript::Internal::VirtualMachine::GetSingleton();
        }
    }

    bool IsAvailable() {
        auto* vm = VM();
        if (!vm) {
            return false;
        }
        // A loaded type info for our script is the cheapest proof the mod's
        // Papyrus half is actually present. Without it the panel should render
        // read-only rather than offering writes that vanish.
        RE::BSTSmartPointer<RE::BSScript::ObjectTypeInfo> typeInfo;
        return vm->GetScriptObjectType(kScript, typeInfo);
    }

    bool SetParentById(const std::string& aChildName, std::int32_t aParentFormID, std::int32_t aIsFather) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }

        // NOTE the FormID is passed as a SIGNED 32-bit int, because Papyrus has
        // no unsigned type. 0xFE21C812 arrives as -31307758 and Game.GetFormEx
        // handles the full range on the other side. Passing it unsigned
        // overflows and resolves to nothing - the same trap the PowerShell
        // helper documents.
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::string(aChildName),
            std::int32_t(aParentFormID),
            std::int32_t(aIsFather));

        return vm->DispatchStaticCall(kScript, "SetParentByIdStatic", args, callback);
    }

    bool RepairRecords() {
        auto* vm = VM();
        if (!vm) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments();
        return vm->DispatchStaticCall(kScript, "RepairRecordsStatic", args, callback);
    }

    bool ChooseTheme(const std::string& aTheme) {
        auto* vm = VM();
        if (!vm || aTheme.empty()) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::string(aTheme));
        return vm->DispatchStaticCall(kScript, "ThemeChosenStatic", args, callback);
    }

    bool ForgetFutureChildren() {
        auto* vm = VM();
        if (!vm) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments();
        return vm->DispatchStaticCall(kScript, "ForgetFutureChildren", args, callback);
    }

    bool AddChild(const std::string& aChildName, std::int32_t aChildFormID,
                  std::int32_t aMotherFormID, std::int32_t aFatherFormID) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::string(aChildName),
            std::int32_t(aChildFormID),
            std::int32_t(aMotherFormID),
            std::int32_t(aFatherFormID));
        return vm->DispatchStaticCall(kScript, "AddChildStatic", args, callback);
    }

    bool ClearParent(const std::string& aChildName, std::int32_t aIsFather) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }
        // ClearParentStatic, not ClearParent. Scaffolding this DLL is what
        // exposed that the clear path had only an INSTANCE entry point, which
        // DispatchStaticCall cannot reach - so the Papyrus side gained a Global
        // twin rather than this side hardcoding our plugin filename to resolve
        // the quest.
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::string(aChildName),
            std::int32_t(aIsFather));

        return vm->DispatchStaticCall(kScript, "ClearParentStatic", args, callback);
    }

    bool SetChildStage(const std::string& aChildName, std::int32_t aStage) {
        auto* vm = VM();
        if (!vm || aChildName.empty() || aStage < 0 || aStage > 5) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::string(aChildName),
            std::int32_t(aStage));

        return vm->DispatchStaticCall(kScript, "SetChildStageStatic", args, callback);
    }

    bool RenameChild(const std::string& aOldName, const std::string& aNewName) {
        auto* vm = VM();
        if (!vm || aOldName.empty() || aNewName.empty() || aOldName == aNewName) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::string(aOldName), std::string(aNewName));

        return vm->DispatchStaticCall(kScript, "RenameChildStatic", args, callback);
    }

    bool AdoptChild(std::int32_t aRefFormID, std::int32_t aStage) {
        auto* vm = VM();
        if (!vm || aRefFormID == 0) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::int32_t(aRefFormID),
            std::int32_t(aStage));

        return vm->DispatchStaticCall(kScript, "AdoptChildStatic", args, callback);
    }

    bool AdoptChildAs(std::int32_t aRefFormID, std::int32_t aStage, std::int32_t aKind) {
        auto* vm = VM();
        if (!vm || aRefFormID == 0) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::int32_t(aRefFormID),
            std::int32_t(aStage),
            std::int32_t(aKind));

        return vm->DispatchStaticCall(kScript, "AdoptChildAsStatic", args, callback);
    }

    bool EditParentsAt(std::int32_t aIndex, std::int32_t aMotherId, std::int32_t aFatherId,
                       std::int32_t aMotherKind, std::int32_t aFatherKind, bool aChangeMother, bool aChangeFather) {
        auto* vm = VM();
        if (!vm || aIndex < 0) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(
            std::int32_t(aIndex),
            std::int32_t(aMotherId),
            std::int32_t(aFatherId),
            std::int32_t(aMotherKind),
            std::int32_t(aFatherKind),
            std::int32_t(aChangeMother ? 1 : 0),
            std::int32_t(aChangeFather ? 1 : 0));

        return vm->DispatchStaticCall(kScript, "EditParentsAtStatic", args, callback);
    }

    bool ForgetChildAt(std::int32_t aIndex) {
        auto* vm = VM();
        if (!vm || aIndex < 0) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::int32_t(aIndex));

        return vm->DispatchStaticCall(kScript, "ForgetChildAtStatic", args, callback);
    }

    bool RestoreChildAt(std::int32_t aIndex) {
        auto* vm = VM();
        if (!vm || aIndex < 0) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::int32_t(aIndex));

        return vm->DispatchStaticCall(kScript, "RestoreChildAtStatic", args, callback);
    }

    bool ResetAllRecords() {
        auto* vm = VM();
        if (!vm) {
            return false;
        }
        // THE ONE PLACE THIS FILE TOUCHES THE STORE, and only to read it. The
        // backup is taken here because Papyrus cannot copy a file, and it has
        // to exist before the script empties the document. Refused without it:
        // a reset with no way back is not something to do on a player's behalf.
        const std::filesystem::path store = Store::Path();
        std::error_code ec;
        if (std::filesystem::exists(store, ec)) {
            const auto stamp = std::chrono::system_clock::to_time_t(std::chrono::system_clock::now());
            std::tm tm{};
            localtime_s(&tm, &stamp);
            char suffix[32];
            std::strftime(suffix, sizeof(suffix), ".before-reset-%Y%m%d%H%M%S", &tm);
            auto backup = store;
            backup += suffix;
            std::filesystem::copy_file(store, backup, std::filesystem::copy_options::overwrite_existing, ec);
            if (ec) {
                SKSE::log::error("Reset refused: could not back up the store ({})", ec.message());
                return false;
            }
            SKSE::log::info("Reset: store backed up as {}", backup.filename().string());
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments();

        return vm->DispatchStaticCall(kScript, "ResetAllRecordsStatic", args, callback);
    }



    bool SetHomeHere(const std::string& aChildName) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::string(aChildName));

        return vm->DispatchStaticCall(kScript, "SetHomeHereStatic", args, callback);
    }

    bool SendChildHome(const std::string& aChildName) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::string(aChildName));

        return vm->DispatchStaticCall(kScript, "SendChildHomeStatic", args, callback);
    }

    bool SendAllChildrenHome() {
        auto* vm = VM();
        if (!vm) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments();

        return vm->DispatchStaticCall(kScript, "SendAllChildrenHomeStatic", args, callback);
    }

    bool SummonChild(const std::string& aChildName) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::string(aChildName));

        return vm->DispatchStaticCall(kScript, "SummonChildStatic", args, callback);
    }

    bool SpawnChildBody(const std::string& aChildName) {
        auto* vm = VM();
        if (!vm || aChildName.empty()) {
            return false;
        }
        auto callback = RE::BSTSmartPointer<RE::BSScript::IStackCallbackFunctor>(new NullCallback());
        auto args = RE::MakeFunctionArguments(std::string(aChildName));

        return vm->DispatchStaticCall(kScript, "SpawnChildBodyStatic", args, callback);
    }
}
