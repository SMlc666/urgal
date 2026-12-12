// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/media/decode_worker.h"

#include <future>
#include <iostream>
#include <vector>

using Bytes = std::vector<unsigned char>;
using Worker = yzk::media::DecodeWorker<Bytes>;
using namespace std::chrono_literals;

static void check(bool condition) {
    if (!condition)
        throw std::runtime_error("async media worker invariant did not hold");
}

template <class Predicate> static void await(Predicate predicate) {
    const auto end = std::chrono::steady_clock::now() + 2s;
    while (!predicate()) {
        check(std::chrono::steady_clock::now() < end);
        std::this_thread::sleep_for(1ms);
    }
}

int main() {
    Worker worker(128);
    std::promise<void> begin, released;
    auto entered = begin.get_future();
    auto after = released.get_future();
    const auto active = worker.submit(80, [&](const auto &cancel) {
        check(!cancel.requested());
        begin.set_value();
        after.wait();
        check(cancel.requested()); // replacement invalidated an active generation
        return Bytes(3, 1);
    });
    check(active != 0 && entered.wait_for(2s) == std::future_status::ready);
    check(worker.submit(49, [](const auto &) { return Bytes{}; }) == 0);
    const auto queued = worker.submit(48, [](const auto &) { return Bytes{4}; });
    check(queued > active && worker.high_water_bytes() == 128);
    const auto newest = worker.submit(40, [](const auto &) { return Bytes{5, 6}; });
    check(newest > queued && worker.reserved_bytes() == 120);
    released.set_value();
    await([&] {
        check(!worker.consume(active, [](const auto &) {}));
        check(!worker.consume(queued, [](const auto &) {}));
        return worker.consume(newest, [&](const auto &current) {
            check(!current.failure && current.value && *current.value == Bytes({5, 6}));
            check(worker.reserved_bytes() == 40);
            // While a consumer copies a result, that result still occupies its budget.
            check(worker.submit(89, [](const auto &) { return Bytes{}; }) == 0);
        });
    });
    check(worker.idle());

    const auto throws = worker.submit(70, [](const auto &) -> Bytes {
        throw std::runtime_error("controlled test failure");
    });
    await([&] { return worker.consume(throws, [](const auto &error) {
        check(!error.value && error.failure);
    }); });
    check(worker.idle());

    // Consuming a result is an exception boundary too.
    const auto callback_throws = worker.submit(100, [](const auto &) { return Bytes{9}; });
    bool handled = false;
    await([&] {
        try {
            worker.consume(callback_throws, [](const auto &) { throw std::runtime_error("consumer"); });
        } catch (const std::runtime_error &) {
            handled = true;
        }
        return handled;
    });
    check(worker.idle());

    std::promise<void> exit_started;
    auto exit_entered = exit_started.get_future();
    std::atomic<bool> exit_notified{false};
    {
        Worker quitting(128);
        check(quitting.submit(80, [&](const auto &cancel) {
            exit_started.set_value();
            await([&] { return cancel.requested(); });
            exit_notified.store(true);
            return Bytes{};
        }) != 0);
        check(exit_entered.wait_for(2s) == std::future_status::ready);
    }
    check(exit_notified.load());
    std::cout << "PASS peak reservation, latest seek, stale suppression, failure, joined shutdown\n";
}
