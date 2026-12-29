// SPDX-License-Identifier: AGPL-3.0-only
//
// What only C++ can test of the shim, one case per process, so that one that ends the program
// doesn't hide the others:
//
//   shim_tests <case> <resources folder>
//
// scripts/test-shim.sh builds and runs them all, with a sanitizer if asked. The shim's sources are
// compiled in, so its own functions are in reach.
#include "../selection.hpp"
#include "../shim.hpp"
#include "sk_prusa_engine.h"

#include <Slic3r/Assert.hpp>
#include <Slic3r/Biz/Preset/HwConfigEvaluator.hpp>
#include <Slic3r/Biz/Preset/IO/BundleLoader.hpp>
#include <Slic3r/Biz/Preset/PresetEvaluator.hpp>
#include <Slic3r/Domain/ConfigBoxesFDM.hpp>

#include <tbb/parallel_for.h>
#include <tbb/parallel_pipeline.h>
#include <tbb/task_arena.h>
#include <tbb/task_group.h>
#include <tbb/task_scheduler_observer.h>

#include <array>
#include <atomic>
#include <chrono>
#include <clocale>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mach/mach.h>
#include <map>
#include <mutex>
#include <new>
#include <thread>
#include <unistd.h>

// Memory that runs out when a test says so, on the thread that says it.
static thread_local bool t_is_out_of_memory = false;

void *operator new(size_t size) {
    void *memory = t_is_out_of_memory ? nullptr : std::malloc(size ? size : 1);
    if (memory == nullptr) throw std::bad_alloc();
    return memory;
}
void *operator new[](size_t size) { return operator new(size); }
void operator delete(void *memory) noexcept { std::free(memory); }
void operator delete[](void *memory) noexcept { std::free(memory); }
void operator delete(void *memory, size_t) noexcept { std::free(memory); }
void operator delete[](void *memory, size_t) noexcept { std::free(memory); }

namespace {

using namespace sk_prusa;
namespace Preset = Slic3r::Domain::Preset;

std::string g_resources;

void expect(bool condition, const std::string &what) {
    if (!condition) throw std::runtime_error(what);
}

std::string text(const char *message) {
    return message ? message : "(no message)";
}

// ---------------------------------------------------------------- a check that fails

// One of PrusaSlicer's own checks, which would end the program.
void check(int value) {
    ASSERT(value != 7, "a check made to fail");
}

// The job that `work` is ends with the check's message, and the next job works.
void fails_with_the_check(const std::function<void()> &work) {
    for (int round = 0; round < 50; ++round) {
        const sk_status status = guarded("job_run", [&] { with_threads(4, work); });
        expect(status == SK_ERR_INTERNAL && text(last_error()).find("a check made to fail") != std::string::npos,
               "status " + std::to_string(status) + ": " + text(last_error()));
        expect(text(last_error_json()).find("\"internal_check\"") != std::string::npos, text(last_error_json()));
        std::atomic<int> sum = 0;
        const sk_status next = guarded("job_run", [&] {
            with_threads(4, [&] { tbb::parallel_for(0, 1000, [&](int each) { sum += each; }); });
        });
        expect(next == SK_OK && sum == 499500, "the next job: " + text(last_error()));
    }
}

void check_in_calling_thread() {
    fails_with_the_check([] { check(7); });
}

void check_in_parallel_for() {
    fails_with_the_check([] { tbb::parallel_for(0, 1000, [](int each) { check(each % 100); }); });
}

void check_in_task_group() {
    fails_with_the_check([] {
        tbb::task_group group;
        for (int each = 0; each < 20; ++each) group.run([each] { check(each); });
        group.wait();
    });
}

void check_in_pipeline() {
    fails_with_the_check([] {
        int next = 0;
        tbb::parallel_pipeline(8, tbb::make_filter<void, int>(tbb::filter_mode::serial_in_order, [&](tbb::flow_control &flow) {
            if (next == 100) flow.stop();
            return next++;
        }) & tbb::make_filter<int, int>(tbb::filter_mode::parallel, [](int each) { check(each); return each; })
           & tbb::make_filter<int, void>(tbb::filter_mode::serial_in_order, [](int) {}));
    });
}

// ---------------------------------------------------------------- through the ABI

struct Engine {
    const sk_engine_vtable *api = sk_prusa_engine(SK_ABI_VERSION_MAJOR);
    sk_engine *engine = nullptr;
    std::filesystem::path folder;

    explicit Engine(int max_threads = 4, const std::string &name = "engine") {
        folder = std::filesystem::temp_directory_path() / ("shim_tests-" + std::to_string(getpid()) + "-" + name);
        std::filesystem::create_directories(folder);
        const json options = {{"resources_dir", g_resources}, {"temp_dir", folder.string()}, {"max_threads", max_threads}};
        ok(api->create(options.dump().c_str(), &engine), "create");
    }
    ~Engine() {
        api->destroy(engine);
        std::error_code ignored;
        std::filesystem::remove_all(folder, ignored);
    }
    void ok(sk_status status, const std::string &call) const {
        expect(status == SK_OK, call + " gave status " + std::to_string(status) + ": " + text(api->last_error()));
    }
    // A configuration of this printer with what it starts with.
    json configuration(const std::string &printer_name) const {
        const char *out = nullptr;
        ok(api->load_profiles(engine, nullptr, &out), "load_profiles");
        const json catalog = json::parse(out);
        for (const json &printer : catalog.at("printers")) {
            if (printer.at("name") != printer_name) continue;
            const json selection = {{"printer", printer.at("id")}, {"process", printer.at("default_process")},
                                    {"filaments", json::array({printer.at("default_filament")})}, {"overrides", json::object()}};
            ok(api->resolve_profiles(engine, selection.dump().c_str(), &out), "resolve_profiles");
            return json::parse(out);
        }
        throw std::runtime_error("no printer " + printer_name);
    }
};

// The four corners of a tetrahedron, 20 mm high.
const float corners[] = {0, 0, 0, 20, 0, 0, 0, 20, 0, 0, 0, 20};
const uint32_t faces[] = {0, 2, 1, 0, 1, 3, 1, 2, 3, 0, 3, 2};

// A check fails in the middle of a real slice: in the progress callback, wherever that is called.
void check_in_slice() {
    const Engine engine;
    const json job_json = {{"config", engine.configuration("Creality Ender-3 Pro 0.4")},
                           {"objects", json::array({{{"name", "part"}, {"mesh", "part"}}})},
                           {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}},
                           {"options", {{"max_threads", 4}}}};
    for (const char *stage : {"perimeters", "infill", "gcode", "nowhere"}) {
        sk_job *job = nullptr;
        engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
        engine.ok(engine.api->job_add_mesh(job, "part", corners, 4, faces, 12), "job_add_mesh");
        const auto progress = [](void *context, double, const char *now) {
            ASSERT(std::string(now ? now : "") != static_cast<const char *>(context), "a check made to fail");
        };
        const sk_status status = engine.api->job_run(job, progress, nullptr, const_cast<char *>(stage));
        if (std::string(stage) == "nowhere") engine.ok(status, "the slice after those that failed");
        else expect(status == SK_ERR_INTERNAL && text(engine.api->last_error()).find("a check made to fail") != std::string::npos,
                    std::string(stage) + ": status " + std::to_string(status) + ", " + text(engine.api->last_error()));
        engine.api->job_destroy(job);
    }
}

// PrusaSlicer says once that it writes the G-code. SlicerKit needs to hear it all the while, to look
// ahead for memory, and not after the slice.
void reports_while_writing() {
    const Engine engine(1, "reports");
    json config = engine.configuration("Creality Ender-3 Pro 0.4");
    config["fill_density"] = "60%";
    config["fill_pattern"] = "gyroid";
    const json job_json = {{"config", config},
                           {"objects", json::array({{{"name", "part"}, {"mesh", "part"}, {"copies", 40}}})},
                           {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}}, {"options", {{"max_threads", 1}}}};
    using Clock = std::chrono::steady_clock;
    struct Reports {
        std::mutex mutex;
        std::vector<std::pair<double, Clock::time_point>> all;
    } reports;
    sk_job *job = nullptr;
    engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
    engine.ok(engine.api->job_add_mesh(job, "part", corners, 4, faces, 12), "job_add_mesh");
    const auto progress = [](void *context, double fraction, const char *) {
        auto &reports = *static_cast<Reports *>(context);
        const std::lock_guard lock(reports.mutex);
        reports.all.emplace_back(fraction, Clock::now());
    };
    engine.ok(engine.api->job_run(job, progress, nullptr, &reports), "job_run");
    const size_t count = reports.all.size();
    std::this_thread::sleep_for(std::chrono::milliseconds(200));
    const std::lock_guard lock(reports.mutex);
    expect(reports.all.size() == count, "a report after the slice");
    std::chrono::duration<double, std::milli> longest{0}, writing{0};
    for (size_t index = 1; index < count; ++index) {
        const auto &[before, then] = reports.all[index - 1];
        const auto &[now, time] = reports.all[index];
        expect(now >= before, "the slice went back");
        if (before < 0.9) continue;
        writing += time - then;
        longest = std::max<std::chrono::duration<double, std::milli>>(longest, time - then);
    }
    std::printf("%zu reports, %.0f ms of writing, at most %.0f ms without a report\n", count, writing.count(), longest.count());
    expect(writing.count() > 100, "too short to tell: " + std::to_string(writing.count()) + " ms");
    expect(longest.count() < writing.count() / 2, std::to_string(longest.count()) + " ms without a report");
    engine.api->job_destroy(job);
}

// PrusaSlicer's app shows a preview before there's G-code, and it takes gigabytes on a large plate.
// Nobody sees one here, so a slice has one result with moves in it: the G-code.
void slice_without_a_preview() {
    const Engine engine;
    const json job_json = {{"config", engine.configuration("Creality Ender-3 Pro 0.4")},
                           {"objects", json::array({{{"name", "part"}, {"mesh", "part"}}})},
                           {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}}};
    sk_job *job = nullptr;
    engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
    engine.ok(engine.api->job_add_mesh(job, "part", corners, 4, faces, 12), "job_add_mesh");
    std::vector<std::string> results;       // the shim calls the log from one thread at a time
    const auto log = [](void *context, sk_log_level level, const char *message) {
        if (level == SK_LOG_DEBUG && text(message).starts_with("result: ")) static_cast<std::vector<std::string> *>(context)->push_back(message);
    };
    const sk_status status = engine.api->job_run(job, nullptr, log, &results);
    engine.api->job_destroy(job);
    engine.ok(status, "job_run");
    std::string all;
    for (const std::string &result : results) all += "\n  " + result;
    expect(results.size() == 1 && !results[0].ends_with(" 0 bytes of G-code"), std::to_string(results.size()) + " results with moves, not one with G-code:" + all);
}

// Engines on threads of their own, as SlicerKit makes one for each list, look at the settings and
// slice. With a cap of one, all of a job runs on its caller's thread, so the thread sanitizer sees
// everything the shim shares between them. Four slices of one plate give one file; the fifth is
// cancelled from another thread.
void side_by_side() {
    struct Watcher {
        std::mutex mutex;
        std::condition_variable changed;
        bool is_slicing = false, is_done = false;
    } watcher;
    const auto slice = [&](const Engine &engine, bool is_cancelled) {
        const auto path = engine.folder / (is_cancelled ? "cancelled.gcode" : "part.gcode");
        const json job_json = {{"config", engine.configuration("Creality Ender-3 Pro 0.4")},
                               {"objects", json::array({{{"name", "part"}, {"mesh", "part"}, {"copies", is_cancelled ? 20 : 1}}})},
                               {"outputs", {{"gcode_path", path.string()}}}, {"options", {{"max_threads", 1}}}};
        sk_job *job = nullptr;
        engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
        engine.ok(engine.api->job_add_mesh(job, "part", corners, 4, faces, 12), "job_add_mesh");
        std::string file;
        if (is_cancelled) {
            std::thread canceller([&] {
                std::unique_lock lock(watcher.mutex);
                watcher.changed.wait(lock, [&] { return watcher.is_slicing || watcher.is_done; });
                engine.api->job_cancel(job);
            });
            const auto progress = [](void *context, double, const char *stage) {
                auto &watcher = *static_cast<Watcher *>(context);
                const std::lock_guard lock(watcher.mutex);
                if (std::string(stage) == "perimeters") watcher.is_slicing = true;
                watcher.changed.notify_all();
            };
            const sk_status status = engine.api->job_run(job, progress, nullptr, &watcher);
            {
                const std::lock_guard lock(watcher.mutex);
                watcher.is_done = true;
                watcher.changed.notify_all();
            }
            canceller.join();
            expect(status == SK_ERR_CANCELLED, "cancelled: status " + std::to_string(status) + ", " + text(engine.api->last_error()));
            expect(!std::filesystem::exists(path), "a cancelled slice left a file");
        } else {
            engine.ok(engine.api->job_run(job, nullptr, nullptr, nullptr), "job_run");
            std::ifstream stream(path, std::ios::binary);
            std::getline(stream, file);     // has the time
            file.assign(std::istreambuf_iterator<char>(stream), {});
        }
        engine.api->job_destroy(job);
        return file;
    };
    std::vector<std::string> files(5), problems(5);
    std::vector<std::thread> threads;
    for (size_t index = 0; index < files.size(); ++index) {
        threads.emplace_back([&, index] {
            try {
                files[index] = slice(Engine(1, "side-" + std::to_string(index)), index == 4);
            } catch (const std::exception &error) {
                problems[index] = error.what();
            }
        });
    }
    for (std::thread &thread : threads) thread.join();
    for (const std::string &problem : problems) expect(problem.empty(), problem);
    expect(files[0].size() > 10000, "a file of " + std::to_string(files[0].size()) + " bytes");
    for (size_t index = 1; index < 4; ++index) expect(files[index] == files[0], "another file for the same plate");
}

// A folder of profiles that isn't there, or holds nonsense, is an error with a message.
void unreadable_profiles() {
    const Engine engine;
    const char *out = nullptr;
    const auto refused = [&](const std::filesystem::path &folder, const char *what) {
        const sk_status status = engine.api->load_profiles(engine.engine, folder.c_str(), &out);
        expect(status != SK_OK && status != SK_ERR_UNSUPPORTED && !text(engine.api->last_error()).empty(),
               std::string(what) + ": status " + std::to_string(status) + ", " + text(engine.api->last_error()));
        std::printf("%s: %s\n", what, text(engine.api->last_error()).c_str());
    };
    refused(engine.folder / "nowhere", "a folder that isn't there");
    const auto vendor = engine.folder / "presets" / "repo" / "Broken";
    std::filesystem::create_directories(vendor);
    std::ofstream(vendor / "vendor.yaml") << "kind: vendor\nid: [Broken\n";
    refused(engine.folder / "presets", "a file that isn't YAML");
}

// A printer whose maker has no tool profile fails one of PrusaSlicer's own checks while it's listed.
void check_while_listing() {
    const Engine engine;
    const auto vendor = engine.folder / "presets" / "repo" / "Acme";
    std::filesystem::create_directories(vendor);
    std::ofstream(vendor / "vendor.yaml") << R"(kind: vendor
id: Acme
name: Acme
version: 1.0.0
features:
  tool:
    nozzle_high_flow: {default: false, user_editable: false}
    nozzle_diameter: {default: 0.4, user_editable: false}
printer_families:
  - {label: Cube, base_model: CUBE, printer_configs_order: [cube]}
---
kind: printer
technology: FFF
name: Acme Cube
id: CUBE
model: {base_model: CUBE, model: CUBE}
tool_count: 1
---
kind: tool
technology: FFF
id: '0.4'
name: '0.4'
features:
  nozzle_diameter: {default: 0.4}
---
kind: sheet
id: standard
name: Standard
type: standard
---
kind: printer_config
id: cube
name: Acme Cube
printer: CUBE
legacy_printer_model: [CUBE]
tool_count: 1
tools:
- tool: '0.4'
sheet: standard
)";
    for (const char *kind : {"printer", "print", "filament"})
        std::ofstream(vendor / (std::string(kind) + ".yaml")) << "kind: " << kind << "\nid: " << kind
            << "\nvariants:\n  - condition: printer.model == \"CUBE\"\n    id: values\n    name: " << kind << "\n";
    const char *out = nullptr;
    const sk_status status = engine.api->load_profiles(engine.engine, (engine.folder / "presets").c_str(), &out);
    expect(status == SK_ERR_INTERNAL && text(engine.api->last_error_json()).find("\"internal_check\"") != std::string::npos,
           "status " + std::to_string(status) + ": " + text(engine.api->last_error_json()));
}

// The profiles stay in memory, and what PrusaSlicer has beside them. Its checks still fail the
// engine's way then, and once the engine is gone.
void check_after_listing() {
    const auto fails = [](const char *when) {
        const sk_status status = guarded("a call", [] { check(7); });
        expect(status == SK_ERR_INTERNAL && text(last_error_json()).find("\"internal_check\"") != std::string::npos,
               std::string(when) + ": " + text(last_error_json()));
    };
    {
        const Engine engine;
        const char *out = nullptr;
        engine.ok(engine.api->load_profiles(engine.engine, nullptr, &out), "load_profiles");
        fails("after the list was made");
        const auto own = std::filesystem::path(g_resources) / "presets";
        engine.ok(engine.api->load_profiles(engine.engine, own.c_str(), &out), "load_profiles");
        fails("after another folder was listed");
    }
    fails("after the engine was destroyed");
}

// ---------------------------------------------------------------- settings

struct Printer {
    const Preset::VendorBundle *vendor;
    Preset::HwPrinterConfig hardware;
};

// Every printer with one tool, with each nozzle that fits.
std::vector<Printer> printers(const Preset::Bundle &bundle) {
    const Slic3r::Biz::Preset::HwConfigEvaluator evaluator;
    std::vector<Printer> found;
    for (const auto &[id, vendor] : bundle.vendor_bundles) {
        for (const auto &entry : vendor.vendor_data.printer_configs) {
            const auto hardware = evaluator.create_printer_config(entry, vendor.vendor_data);
            if (hardware.technology != Slic3r::Domain::PrinterTechnology::FFF || hardware.tool_count != 1 || !hardware.feeders.empty())
                continue;
            const auto &tools = vendor.vendor_data.defs.at(hardware.technology).tools;
            for (auto tool = evaluator.iterate_tools(hardware, tools); tool != std::end(tool); ++tool) {
                found.push_back({&vendor, hardware});
                found.back().hardware.tools = {Slic3r::Biz::Preset::from_def(vendor.vendor_data, *tool)};
            }
        }
    }
    return found;
}

// For every printer and nozzle, each print setting and each filament comes back out of the flat
// list as it went in.
void settings_round_trip() {
    Slic3r::Biz::Preset::IO::BundlePaths paths;
    paths.app_bundle_path = g_resources + "/presets";
    const auto bundle = Slic3r::Biz::Preset::IO::load_bundle(paths);
    const auto all = printers(bundle);
    expect(all.size() > 100, "only " + std::to_string(all.size()) + " printers");
    // One evaluator per vendor, as the shim has.
    std::map<const Preset::VendorBundle *, std::unique_ptr<Slic3r::Biz::Preset::PresetEvaluator>> evaluators;
    for (const Printer &printer : all) {
        auto &evaluator = evaluators[printer.vendor];
        if (!evaluator)
            evaluator = std::make_unique<Slic3r::Biz::Preset::PresetEvaluator>(printer.vendor->presets, printer.vendor->vendor_data.info);
    }
    std::atomic<int> count = 0;
    tbb::parallel_for(size_t(0), all.size(), [&](size_t index) {
        const Printer &printer = all[index];
        const auto evaluated = evaluators.at(printer.vendor)->evaluate(printer.hardware);
        expect(!evaluated.empty(), "no profile for " + printer.hardware.name);
        const auto &prints = evaluated.front().prints;
        const auto comes_back = [&](const Preset::EvaluatedPrintPreset &print, const Preset::EvaluatedMaterialPreset &filament) {
            Preset::SelectedPreset selection{
                .hw_config = printer.hardware,
                .printer = evaluated.front().preset,
                .print = print.preset,
                .materials = {filament.preset},
                .material_matdb_uuids = Preset::MatDbUuids(1),
                .macro_overrides = Slic3r::Domain::MacroOverridesMapFDM{},
            };
            selection.tools.push_back(print.tools.empty() || print.tools.front().empty()
                ? Slic3r::Biz::Preset::PresetEvaluator::tool_print_placeholder(print.preset, printer.hardware)
                : print.tools.front().front().preset);
            const auto after = selection_from(flattened(selection));
            const std::string which = printer.hardware.name + ", " + print.preset.name + ", " + filament.preset.name;
            expect(after.config() == selection.config(), "other settings: " + which);
            expect(after.hw_config.has_same_values(selection.hw_config), "other hardware: " + which);
            expect(after.print.name == selection.print.name && after.materials.front().name == selection.materials.front().name,
                   "other names: " + which);
            ++count;
        };
        for (const auto &print : prints) comes_back(print, print.materials.front().front());
        for (const auto &filament : prints.front().materials.front()) comes_back(prints.front(), filament);
    });
    std::printf("%d selections of %zu printers came back\n", count.load(), all.size());
}

// A cap of one thread holds for the profiles too, from the first file on. The calling thread is in an
// arena with room for others: they join in what PrusaSlicer does outside of the engine's limit.
void profiles_on_one_thread() {
    struct Watcher : tbb::task_scheduler_observer {
        std::atomic<int> joined = 0;
        explicit Watcher(tbb::task_arena &arena) : task_scheduler_observer(arena) { observe(true); }
        ~Watcher() override { observe(false); }
        void on_scheduler_entry(bool is_worker) override { joined += is_worker; }
    };
    const Engine engine(1);
    tbb::task_arena arena(4);
    Watcher watcher(arena);
    arena.execute([&] { engine.configuration("Creality Ender-3 Pro 0.4"); });
    expect(watcher.joined == 0, "other threads joined in " + std::to_string(watcher.joined) + " times");
}

// Without memory for the message either, a call still gives its status and some message, and
// nothing it throws gets out.
void out_of_memory() {
    const Engine engine;
    sk_job *job = nullptr;
    const auto gives = [&](sk_status wanted, const char *what, const auto &call) {
        sk_status status = SK_OK;
        bool has_message = false, got_out = false;
        t_is_out_of_memory = true;
        try {
            status = call();
            has_message = engine.api->last_error() != nullptr && *engine.api->last_error() != 0;
            engine.api->last_error_json();
        } catch (...) {
            got_out = true;
        }
        t_is_out_of_memory = false;
        expect(!got_out, std::string(what) + ": an exception crossed the C interface");
        expect(status == wanted && has_message, std::string(what) + ": status " + std::to_string(status) + ", " + text(engine.api->last_error()));
    };
    gives(SK_ERR_INVALID_ARGUMENT, "job_create without an engine", [&] { return engine.api->job_create(nullptr, "{}", &job); });
    gives(SK_ERR_OUT_OF_MEMORY, "job_create", [&] { return engine.api->job_create(engine.engine, "{\"config\": {}, \"objects\": []}", &job); });
    gives(SK_ERR_EMPTY_PLATE, "a failure with its detail", [&] {
        return fail(SK_ERR_EMPTY_PLATE, ErrorDetail{.code = "x", .message = "y"});
    });
    // The next error has its own message again.
    expect(engine.api->job_create(engine.engine, "{}", &job) == SK_ERR_INVALID_ARGUMENT
           && text(engine.api->last_error()).find("config") != std::string::npos, text(engine.api->last_error()));
}

// What a job refuses, the check finds: a configuration that doesn't say which printer it's for.
void check_finds_missing_profiles() {
    const Engine engine;
    json config = engine.configuration("Creality Ender-3 Pro 0.4");
    const auto issues = [&] {
        const char *out = nullptr;
        engine.ok(engine.api->validate_config(engine.engine, config.dump().c_str(), &out), "validate_config");
        return json::parse(out).at("issues");
    };
    expect(issues().empty(), "a configuration that's whole: " + issues().dump());
    config.erase(profiles_key);
    const json found = issues();
    expect(found.size() == 1 && found[0].at("key") == profiles_key && found[0].at("severity") == "error", found.dump());
    const json job_json = {{"config", config}, {"objects", json::array({{{"name", "part"}, {"mesh", "part"}}})},
                           {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}}};
    sk_job *job = nullptr;
    expect(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job) == SK_ERR_INVALID_CONFIG, "the job took it");
}

// Fuzzy skin puts a point on the wall at each step, and with steps of nothing it never gets to the
// wall's end. The job refuses that before it starts, and the check finds it.
void fuzzy_skin_without_a_step() {
    const Engine engine;
    json config = engine.configuration("Creality Ender-3 Pro 0.4");
    const auto issues = [&] {
        const char *out = nullptr;
        engine.ok(engine.api->validate_config(engine.engine, config.dump().c_str(), &out), "validate_config");
        return json::parse(out).at("issues");
    };
    const auto create = [&] {
        const json job_json = {{"config", config}, {"objects", json::array({{{"name", "part"}, {"mesh", "part"}}})},
                               {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}}};
        sk_job *job = nullptr;
        const sk_status status = engine.api->job_create(engine.engine, job_json.dump().c_str(), &job);
        engine.api->job_destroy(job);
        return status;
    };
    config["fuzzy_skin_point_dist"] = "0";
    expect(issues().empty() && create() == SK_OK, "without fuzzy skin the distance doesn't matter: " + issues().dump());
    config["fuzzy_skin"] = "external";
    for (const char *distance : {"0", "0.009"}) {
        config["fuzzy_skin_point_dist"] = distance;
        const json found = issues();
        expect(found.size() == 1 && found[0].at("key") == "fuzzy_skin_point_dist" && found[0].at("severity") == "error", distance + (": " + found.dump()));
        const sk_status status = create();
        expect(status == SK_ERR_INVALID_CONFIG && text(engine.api->last_error_json()).find("fuzzy_skin_point_dist") != std::string::npos,
               std::string(distance) + ": status " + std::to_string(status) + ", " + text(engine.api->last_error()));
    }
    config["fuzzy_skin_point_dist"] = "0.01";
    expect(issues().empty() && create() == SK_OK, "0.01: " + issues().dump());
}

// The estimate for the tetrahedron, 10% wider than it is, with 37.5% infill.
json estimate_of(const Engine &engine, double scale) {
    json config = engine.configuration("Creality Ender-3 Pro 0.4");
    config["fill_density"] = "37.5%";
    const json transform = {1.1 * scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, scale, 0, 0, 0, 0, 1};
    const json job_json = {{"config", config}, {"objects", json::array({{{"name", "part"}, {"mesh", "part"}, {"transform", transform}}})},
                           {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}}};
    sk_job *job = nullptr;
    engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
    engine.ok(engine.api->job_add_mesh(job, "part", corners, 4, faces, 12), "job_add_mesh");
    const char *out = nullptr;
    engine.ok(engine.api->job_estimate(job, &out), "job_estimate");
    const json estimate = json::parse(out);
    engine.api->job_destroy(job);
    return estimate;
}

int64_t estimate(const Engine &engine, double scale) { return estimate_of(engine, scale).at("peak_bytes_estimate").get<int64_t>(); }

// An app may set the C locale, and half of the world writes 37,5.
void estimate_in_any_locale() {
    const Engine engine;
    const int64_t in_c = estimate(engine, 5);
    expect(std::setlocale(LC_ALL, "de_DE.UTF-8") != nullptr, "this Mac has no German locale");
    const int64_t in_german = estimate(engine, 5);
    std::setlocale(LC_ALL, "C");
    expect(in_german == in_c, std::to_string(in_german) + " bytes in German, and " + std::to_string(in_c) + " in C");
}

// More than any number of bytes is still a lot, never nothing or less.
void estimate_of_an_extreme_scale() {
    const Engine engine;
    for (const double scale : {1e30, 1e200}) {
        const int64_t bytes = estimate(engine, scale);
        expect(bytes >= int64_t(1) << 60, std::to_string(bytes) + " bytes at " + std::to_string(scale));
    }
    const auto notes = [&](double scale) { return estimate_of(engine, scale).at("notes").dump(); };
    expect(notes(1e30).find("larger than PrusaSlicer can slice") != std::string::npos, "no note on the size: " + notes(1e30));
    expect(notes(1).find("larger") == std::string::npos, "a note on a part that fits: " + notes(1));
}

struct Mesh {
    std::vector<float> corners;
    std::vector<uint32_t> faces;
};

// A block of 200 x 200 x 100 mm with 1,600 round holes from top to bottom.
Mesh pegboard() {
    Mesh mesh;
    std::map<std::array<int, 3>, uint32_t> known;           // neighbors share the points between them
    const auto point = [&](double x, double y, double z) {
        const std::array<int, 3> key = {int(std::lround(x * 1000)), int(std::lround(y * 1000)), int(std::lround(z * 1000))};
        const auto [found, is_new] = known.try_emplace(key, uint32_t(known.size()));
        if (is_new) for (const int each : key) mesh.corners.push_back(float(each) / 1000);
        return found->second;
    };
    const auto square = [&](uint32_t a, uint32_t b, uint32_t c, uint32_t d) {
        for (const uint32_t corner : {a, b, c, a, c, d}) mesh.faces.push_back(corner);
    };
    for (int cell = 0; cell < 1600; ++cell) {
        const double x = 5 * (cell % 40) + 2.5, y = 5 * (cell / 40) + 2.5;
        for (int side = 0; side < 24; ++side) {
            const auto at = [&](int step, bool is_rim, double z) {
                const double angle = M_PI / 12 * ((side + step) % 24), along = std::cos(angle), across = std::sin(angle);
                const double radius = is_rim ? 1 : 2.5 / std::max(std::abs(along), std::abs(across));
                return point(x + radius * along, y + radius * across, z);
            };
            square(at(0, true, 100), at(0, false, 100), at(1, false, 100), at(1, true, 100));
            square(at(0, true, 0), at(1, true, 0), at(1, false, 0), at(0, false, 0));
            square(at(0, true, 0), at(0, true, 100), at(1, true, 100), at(1, true, 0));
            const uint32_t from = at(0, false, 0), to = at(1, false, 0);
            for (const int axis : {0, 1}) {
                const float place = mesh.corners[3 * from + axis];
                if (place == mesh.corners[3 * to + axis] && (place == 0 || place == 200)) square(from, to, at(1, false, 100), at(0, false, 100));
            }
        }
    }
    return mesh;
}

// A ball of 100 mm with 998,000 triangles.
Mesh fine_ball() {
    const uint32_t rings = 500, columns = 1000;
    Mesh mesh;
    const auto add = [&](double x, double y, double z) { for (const double each : {x, y, z}) mesh.corners.push_back(float(50 * each)); };
    add(0, 0, -1);
    for (uint32_t ring = 1; ring < rings; ++ring)
        for (uint32_t column = 0; column < columns; ++column) {
            const double down = M_PI * ring / rings, around = 2 * M_PI * column / columns;
            add(std::sin(down) * std::cos(around), std::sin(down) * std::sin(around), -std::cos(down));
        }
    add(0, 0, 1);
    const uint32_t top = uint32_t(mesh.corners.size() / 3 - 1);
    const auto at = [&](uint32_t ring, uint32_t column) { return ring == 0 ? 0 : ring == rings ? top : 1 + (ring - 1) * columns + column % columns; };
    for (uint32_t ring = 0; ring < rings; ++ring)
        for (uint32_t column = 0; column < columns; ++column) {
            const uint32_t a = at(ring, column), b = at(ring, column + 1), c = at(ring + 1, column + 1), d = at(ring + 1, column);
            if (ring > 0) for (const uint32_t corner : {a, b, c}) mesh.faces.push_back(corner);
            if (ring < rings - 1) for (const uint32_t corner : {a, c, d}) mesh.faces.push_back(corner);
        }
    return mesh;
}

// What iOS counts against an app's limit, in megabytes: now, and at its highest.
std::pair<double, double> footprint() {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    expect(task_info(mach_task_self(), TASK_VM_INFO, task_info_t(&info), &count) == KERN_SUCCESS, "task_info");
    return {double(info.phys_footprint) / 1048576, double(info.ledger_phys_footprint_peak) / 1048576};
}

// An estimate that takes as much as a slice would end the app that asks.
void estimates_within(const Mesh &mesh, double megabytes) {
    const Engine engine;
    const json job_json = {{"config", engine.configuration("Creality Ender-3 Pro 0.4")},
                           {"objects", json::array({{{"name", "part"}, {"mesh", "part"}}})},
                           {"outputs", {{"gcode_path", (engine.folder / "part.gcode").string()}}}};
    sk_job *job = nullptr;
    engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
    engine.ok(engine.api->job_add_mesh(job, "part", mesh.corners.data(), mesh.corners.size() / 3, mesh.faces.data(), mesh.faces.size()), "job_add_mesh");
    const auto [before, highest_before] = footprint();
    const auto start = std::chrono::steady_clock::now();
    const char *out = nullptr;
    engine.ok(engine.api->job_estimate(job, &out), "job_estimate");
    const std::chrono::duration<double> seconds = std::chrono::steady_clock::now() - start;
    const std::string answer = text(out);
    engine.api->job_destroy(job);
    const double highest = footprint().second, more = highest - before;
    // The profiles may have taken more before it.
    std::printf("%zu triangles: %s%.0f MB more, %.1f s, %s\n", mesh.faces.size() / 3, highest > highest_before ? "" : "at most ", more, seconds.count(), answer.c_str());
#if __has_feature(address_sanitizer)
    megabytes *= 5;                         // it keeps what's freed for a while
#endif
    expect(more < megabytes, "the estimate took " + std::to_string(int(more)) + " MB");
}

void estimate_of_many_holes() {
    estimates_within(pegboard(), 300);
}

void estimate_of_a_million_triangles() {
    estimates_within(fine_ball(), 300);
}

// A job cancelled while another one runs has no message, whatever failed before it.
void cancelled_while_waiting() {
    const Engine engine;
    const auto job = [&](const char *name) {
        const json job_json = {{"config", engine.configuration("Creality Ender-3 Pro 0.4")},
                               {"objects", json::array({{{"name", name}, {"mesh", "part"}}})},
                               {"outputs", {{"gcode_path", (engine.folder / name).string()}}}};
        sk_job *job = nullptr;
        engine.ok(engine.api->job_create(engine.engine, job_json.dump().c_str(), &job), "job_create");
        engine.ok(engine.api->job_add_mesh(job, "part", corners, 4, faces, 12), "job_add_mesh");
        return job;
    };
    struct Gate {
        std::mutex mutex;
        std::condition_variable changed;
        bool is_running = false, may_go_on = false;
    } gate;
    sk_job *running = job("running"), *waiting = job("waiting");
    std::thread other([&] {
        engine.api->job_run(running, [](void *context, double, const char *) {
            auto &gate = *static_cast<Gate *>(context);
            std::unique_lock lock(gate.mutex);
            gate.is_running = true;
            gate.changed.notify_all();
            gate.changed.wait(lock, [&] { return gate.may_go_on; });
        }, nullptr, &gate);
    });
    {
        std::unique_lock lock(gate.mutex);
        gate.changed.wait(lock, [&] { return gate.is_running; });
    }
    const char *out = nullptr;
    const sk_status before = engine.api->job_result_json(waiting, &out);
    const bool has_failed = before != SK_OK && engine.api->last_error() != nullptr;
    engine.api->job_cancel(waiting);
    const sk_status status = engine.api->job_run(waiting, nullptr, nullptr, nullptr);
    const std::string message = text(engine.api->last_error());
    const bool has_message = engine.api->last_error() != nullptr;
    {
        const std::lock_guard lock(gate.mutex);
        gate.may_go_on = true;
        gate.changed.notify_all();
    }
    other.join();
    engine.api->job_destroy(running);
    engine.api->job_destroy(waiting);
    expect(has_failed, "the call before it was meant to fail");
    expect(status == SK_ERR_CANCELLED && !has_message, "status " + std::to_string(status) + ", " + message);
}

const std::map<std::string, void (*)()> cases = {
    {"out-of-memory", out_of_memory},
    {"check-finds-missing-profiles", check_finds_missing_profiles},
    {"cancelled-while-waiting", cancelled_while_waiting},
    {"estimate-in-any-locale", estimate_in_any_locale},
    {"estimate-of-an-extreme-scale", estimate_of_an_extreme_scale},
    {"estimate-of-many-holes", estimate_of_many_holes},
    {"estimate-of-a-million-triangles", estimate_of_a_million_triangles},
    {"check-in-calling-thread", check_in_calling_thread},
    {"check-in-parallel-for", check_in_parallel_for},
    {"check-in-task-group", check_in_task_group},
    {"check-in-pipeline", check_in_pipeline},
    {"check-in-slice", check_in_slice},
    {"slice-without-a-preview", slice_without_a_preview},
    {"reports-while-writing", reports_while_writing},
    {"side-by-side", side_by_side},
    {"profiles-on-one-thread", profiles_on_one_thread},
    {"unreadable-profiles", unreadable_profiles},
    {"check-while-listing", check_while_listing},
    {"check-after-listing", check_after_listing},
    {"fuzzy-skin-without-a-step", fuzzy_skin_without_a_step},
    {"settings-round-trip", settings_round_trip},
};

} // namespace

// oneTBB changes its list of thread limits under a lock (global_control.cpp, my_list_mutex). The core
// is built without the sanitizer, which so sees the change, in the C++ library's functions that the
// two share, but not the lock. Only oneTBB has this type, so a race in the shim is still reported.
extern "C" __attribute__((used, visibility("default"))) const char *__tsan_default_suppressions() {
    return "race:tbb::detail::r1::control_storage\n";
}

int main(int argc, char **argv) {
    const auto found = argc == 3 ? cases.find(argv[1]) : cases.end();
    if (found == cases.end()) {
        std::fprintf(stderr, "usage: shim_tests <case> <resources folder>. The cases:\n");
        for (const auto &[name, run] : cases) std::fprintf(stderr, "  %s\n", name.c_str());
        return 2;
    }
    g_resources = argv[2];
    sk_prusa_engine(SK_ABI_VERSION_MAJOR);  // sets the handler for failed checks
    try {
        found->second();
    } catch (const std::exception &error) {
        std::printf("FAILED %s: %s\n", argv[1], error.what());
        return 1;
    }
    std::printf("passed %s\n", argv[1]);
    return 0;
}
