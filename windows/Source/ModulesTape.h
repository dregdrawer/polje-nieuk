// tape: a tape machine (a port of Tape.swift).
#pragma once
#include "Modules.h"

namespace pn {

namespace TapeLayout {
    constexpr int rec = 0, play = 1, stop = 2, rtz = 3, clear = 4;
    constexpr int speed = 5, motor = 6, wow = 7, flutter = 8, drive = 9, quality = 10, hiss = 11, age = 12;
    constexpr int loop = 13, level = 14, dry = 15, monitor = 16;
    constexpr int posSlot = 0, lengthSlot = 1, speedSlot = 2, stateSlot = 3, levelSlot = 4, capacitySlot = 5;
    constexpr double seconds = 180.0;
}

/// The UI moves the tape (seconds); false when `n` isn't a tape.
bool tapeSeek(DSPNode* n, double seconds);

Factory factoryTape(const std::string& kind);

} // namespace pn
