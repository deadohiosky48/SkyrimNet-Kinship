#include "PCH.h"

#include "src/Decorators.h"
#include "src/GrowUp.h"
#include "src/Hotkey.h"
#include "src/Kin.h"
#include "src/Natives.h"
#include "src/Signals.h"
#include "src/Store.h"
#include "src/Ui.h"

namespace {

    void InitLogging() {
        auto path = SKSE::log::log_directory();
        if (!path) {
            return;
        }
        *path /= "SkyrimNetKinship.log";
        auto sink = std::make_shared<spdlog::sinks::basic_file_sink_mt>(path->string(), true);
        auto log = std::make_shared<spdlog::logger>("global", std::move(sink));
        log->set_level(spdlog::level::info);
        log->flush_on(spdlog::level::info);
        spdlog::set_default_logger(std::move(log));
        spdlog::set_pattern("[%H:%M:%S.%e] [%l] %v");
    }

    void OnMessage(SKSE::MessagingInterface::Message* a_msg) {
        // kDataLoaded, not kPostLoad: the kin index reads the loaded plugins,
        // and Magelight's renderer has to be up before it takes a view.
        if (a_msg->type == SKSE::MessagingInterface::kDataLoaded) {
            Kinship::Kin::Index();
            Kinship::Decorators::Register();
            Kinship::Ui::Init();
            Kinship::Hotkey::Attach();
            Kinship::Hotkey::StartWatching();
        } else if (a_msg->type == SKSE::MessagingInterface::kNewGame) {
            Kinship::Signals::OnLoad();
        } else if (a_msg->type == SKSE::MessagingInterface::kPostLoadGame) {
            Kinship::Decorators::OnLoad();
            Kinship::Signals::OnLoad();
            Kinship::GrowUp::RedrawAfterLoad();
        }
    }
}

SKSEPluginLoad(const SKSE::LoadInterface* a_skse) {
    InitLogging();
    SKSE::Init(a_skse);

    SKSE::log::info("SkyrimNet Kinship plugin loading");

    // Papyrus natives, registered before the messaging listener so the VM has
    // them the moment scripts run. Failure here is not fatal - SNKin_Bridge
    // verifies the effect of every native call and degrades when it did not
    // happen, so a missing registration costs the home anchor and nothing else.
    Kinship::Natives::Register(SKSE::GetPapyrusInterface());
    Kinship::GrowUp::RegisterSerialization();

    // Required since 1.11: the Kinship window and its hotkey, the naming box,
    // growing up and each save's own copy of the records all live here. The
    // Papyrus half still owns every write to the records.
    if (!SKSE::GetMessagingInterface()->RegisterListener(OnMessage)) {
        SKSE::log::error("Could not register the messaging listener - Kinship window, naming box and family lookups disabled");
        return false;
    }

    return true;
}
