// tape: a tape machine (a port of Tape.swift).
#pragma once
#include "Modules.h"

namespace pn {

namespace TapeLayout {
    constexpr int rec = 0, play = 1, stop = 2, rtz = 3, clear = 4;
    constexpr int speed = 5, motor = 6, wow = 7, flutter = 8, drive = 9, quality = 10, hiss = 11, age = 12;
    constexpr int loop = 13, level = 14, dry = 15, monitor = 16;
    constexpr int mode = 17, sync = 18, loopTime = 19, keep = 20;
    constexpr double syncBeats[] = { 0, 1, 2, 4, 8, 16, 32, 64 };
    constexpr int syncCount = 8;
    constexpr int posSlot = 0, lengthSlot = 1, speedSlot = 2, stateSlot = 3, levelSlot = 4, capacitySlot = 5;
    constexpr int loopSlot = 6, beatsSlot = 7;
    constexpr double seconds = 180.0;
}

/// The UI moves the tape (seconds); false when `n` isn't a tape.
bool tapeSeek(DSPNode* n, double seconds);
/// A hand on the tape: 0 none, 1 holding it (brakes to a stop), 2 moving it at `speed` (×).
void tapeHand(DSPNode* n, int mode, double speed);

Factory factoryTape(const std::string& kind);

} // namespace pn
