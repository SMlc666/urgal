// SPDX-License-Identifier: GPL-3.0-or-later
#include "../tools/codec/media/decode_worker.h"
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <thread>
#include <vector>

using namespace yzk::media;

static void check(bool good, const char *message) {
    if (!good) { std::cerr << message << '\n'; std::exit(1); }
}

int main() {
    MediaBudget budget(100);
    auto peak = budget.acquire(charge(MediaBytes::scratch, 80));
    check(peak.has_value(), "initial peak admitted");
    auto source = peak->transfer(MediaBytes::scratch, charge(MediaBytes::source, 40));
    check(source.has_value(), "transfer source");
    auto pcm = peak->transfer(MediaBytes::scratch, charge(MediaBytes::pcm, 30));
    check(pcm.has_value(), "transfer PCM");
    check(!peak->transfer(MediaBytes::scratch, charge(MediaBytes::frame, 11)), "excess donation refused");
    check(budget.snapshot().total == 80, "donation cannot change total");
    check(budget.snapshot().by_kind == MediaCharges{40, 30, 0, 10}, "class breakdown");
    check(!peak->resize({0, UINT64_MAX, 1, 0}), "overflow in admission refused transactionally");
    check(budget.snapshot().by_kind == MediaCharges{40, 30, 0, 10}, "failed resize keeps original");
    auto borrowed = std::make_shared<MediaBudget::Lease>(std::move(*source));
    auto audio_source = borrowed;
    borrowed.reset();
    check(budget.snapshot().by_kind[0] == 40, "shared sound+video source charged once");
    audio_source.reset();
    check(budget.snapshot().by_kind[0] == 0, "source released on last owner");
    peak.reset();
    pcm.reset();
    check(budget.snapshot().total == 0, "independent donation ownership released");

    // The boundary test retains the running generation until neutral job
    // memory has left the worker, even though it cannot publish anymore.
    DecodeWorker<int> worker(100);
    std::mutex gate;
    std::condition_variable signal;
    bool running = false, reap = false;
    auto queued = budget.acquire(charge(MediaBytes::scratch, 75));
    check(queued.has_value(), "queue lease");
    const auto generation = worker.submit(75, [&](const auto &) {
        std::unique_lock<std::mutex> lock(gate);
        running = true;
        signal.notify_one();
        signal.wait(lock, [&] { return reap; });
        return 1;
    }, std::move(*queued));
    check(generation != 0, "queue admission");
    {
        std::unique_lock<std::mutex> lock(gate);
        check(signal.wait_for(lock, std::chrono::seconds(10), [&] { return running; }), "worker entered request");
    }
    worker.cancel();
    check(!worker.idle() && budget.snapshot().total == 75, "running cancelled worker holds reservation");
    std::thread second_owner([&] {
        check(!budget.acquire(charge(MediaBytes::frame, 26)), "concurrent overcommit refused");
        auto exact = budget.acquire(charge(MediaBytes::frame, 25));
        check(exact.has_value() && budget.snapshot().total == 100, "concurrent exact fit");
    });
    second_owner.join();
    {
        std::lock_guard<std::mutex> lock(gate);
        reap = true;
    }
    signal.notify_one();
    worker.wait_idle();
    check(budget.snapshot().total == 0 && budget.snapshot().high_water == 100, "post-cancel reap");

    auto run = budget.acquire(charge(MediaBytes::scratch, 60));
    check(run.has_value(), "ready lease admitted");
    const auto ready_generation = worker.submit(60, [](const auto &) { return 8; }, std::move(*run));
    std::optional<MediaBudget::Lease> published;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(10);
    while (!worker.consume(ready_generation, [&](auto &event) {
        check(event.value == 8 && budget.snapshot().total == 60, "completion reserves through publication");
        published = event.lease.transfer(MediaBytes::scratch, charge(MediaBytes::frame, 20));
        check(published.has_value(), "ready frame ownership transferred");
    })) {
        check(std::chrono::steady_clock::now() < deadline, "worker completion bounded by timeout");
        std::this_thread::yield();
    }
    check(worker.idle() && budget.snapshot().total == 20 && budget.snapshot().by_kind[2] == 20,
        "published frame outlives its worker");
    published.reset();
    check(budget.snapshot().total == 0, "released display frame");
}
