// Lets an app run this server inside its own process (iPhone apps can't start other programs): the app loads the
// server as a library, calls main() on a thread, and stops it with ogai_engine_stop(port).
#pragma once

#include <cstdlib>
#include <functional>
#include <map>
#include <mutex>
#include <utility>

#if defined(_WIN32)
#define OGAI_ENGINE_API extern "C" __declspec(dllexport)
#else
#define OGAI_ENGINE_API extern "C" __attribute__((visibility("default")))
#endif

namespace ogai {

inline std::mutex & engine_mutex() { static std::mutex m; return m; }
inline std::map<int, std::function<void()>> & engine_stops() { static std::map<int, std::function<void()>> s; return s; }

// set by the app: the process's signals belong to the app, not to the server
inline bool engine_in_app() { const char * v = std::getenv("OGAI_ENGINE_IN_APP"); return v != nullptr && *v == '1'; }

// While it lives, ogai_engine_stop(port) calls stop. Must be declared after everything stop uses.
struct engine_running {
    int port;
    engine_running(int port_, std::function<void()> stop) : port(port_) {
        std::lock_guard<std::mutex> lock(engine_mutex());
        engine_stops()[port] = std::move(stop);
    }
    ~engine_running() {
        std::lock_guard<std::mutex> lock(engine_mutex());
        engine_stops().erase(port);
    }
    engine_running(const engine_running &) = delete;
    engine_running & operator=(const engine_running &) = delete;
};

} // namespace ogai

// false: no server is running on this port (yet). Safe to call again until main() returns.
OGAI_ENGINE_API bool ogai_engine_stop(int port);
