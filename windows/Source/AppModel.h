// The app's state and every edit (AppModel.swift): the patch, undo, selection, cables, groups, automation,
// audio devices, files, autosave, audio buffers. Same behaviour as the Mac / iPad app.
#pragma once
#include "ModulesPlugin.h"
#include "UIBase.h"

namespace pn {
class ArrangeNode;
struct ArrangeTake;


struct PendingCable { juce::String node; int port = 0; bool fromOutput = true; Pt point; };
struct DeviceChoice { juce::String id, name; };
struct HelpTopic { juce::String id, title, body; bool operator==(const HelpTopic& o) const { return id == o.id; } };

namespace ControlLink {
    struct Update { juce::String node; int index; float value; };
    bool isControl(const Patch& p, const juce::String& id);
    Patch reconciled(const Patch& p);
    std::vector<Update> updates(const Patch& p, const juce::String& id, int index, float value);
}

namespace TidyLayout { std::map<juce::String, Pt> layout(const Patch& p, const HardwareCounts& hw); }

namespace PatchStore {
    juce::File folder();
    juce::File autosaveFile();
    juce::File defaultFile();
    juce::File defaultAudioFolder();
    std::optional<Patch> loadAutosave();
    void saveAutosave(const Patch& p);
    std::optional<Patch> loadUserDefault();
    Patch builtIn();
    Patch makeDefault();
}

/// A photo behind the whole canvas (colours panel -> background picture): fills the window, stays still while
/// you pan and zoom. Copied into the app's folder.
namespace BackgroundPicture {
    const juce::Image& image();          // invalid when none is set
    bool set(const juce::File& f);
    void remove();
}

class AppModel : public juce::AudioIODeviceCallback, private juce::AsyncUpdater, private juce::Timer {
public:
    AppModel();
    ~AppModel() override;

    // ---------------------------------------------------------------- state
    Patch patch;
    GraphHost host;
    std::set<juce::String> selectedNodes;
    juce::String selectedCable;
    std::optional<PendingCable> pendingCable;
    std::optional<Pt> finderAt;               // canvas point where the module list is open
    juce::String replaceTarget;
    Pt viewOffset { 30, 30 };
    float viewScale = 1;
    bool isZooming = false;
    Pt viewSize;
    bool selectMode = false, helpMode = false, showFiles = false, showColours = false, hideCables = false, lightScheme = false, showMap = false;
    std::vector<HelpTopic> helpTopics;
    // view > Select type: every box of the ticked sections gets a frame in that section's colour (several at once).
    // Independent of a box's own highlight (both frames show). Remembered between launches.
    std::set<std::string> typeHighlights;
    void toggleTypeHighlight(const std::string& category);
    void setTypeHighlights(std::set<std::string> s);
    static const std::map<std::string, juce::String> categoryColours;
    std::optional<juce::String> typeColour(const PatchNode& n) const;
    bool hasSection(const std::string& category) const;
    bool isRunning = false;
    int transport = 0;                        // 0 play, 1 pause, 2 stop
    juce::String audioStatus = "audio off";
    juce::String audioError;
    HardwareCounts hw;
    std::vector<DeviceChoice> inputChoices, outputChoices;
    juce::String inputUID, outputUID;         // "" = automatic / default, "none" / "off"
    juce::String inputName = juce::String::fromUTF8("\xe2\x80\x94"), outputName = juce::String::fromUTF8("\xe2\x80\x94");
    std::vector<juce::File> browserFolders;
    std::set<juce::String> autoRecording, insertCandidates;
    /// drum rolls / piano roll: the eraser is on (a press or drag on the grid clears what it passes over; not saved)
    std::set<juce::String> erasing;
    void toggleEraser(const juce::String& id) { if (erasing.count(id)) erasing.erase(id); else erasing.insert(id); }
    std::map<juce::String, std::set<int>> loadingPads;
    juce::String audioImportTarget;
    bool hasUserDefault = false;
    float appCPU = 0;

    /// boxes being dragged (canvas points); the patch is written once when they're let go
    struct DragState { std::set<juce::String> ids; Pt delta; Pt offset(const juce::String& id) const { return ids.count(id) ? delta : Pt(); } } dragState;
    std::function<void()> onDragMoved;

    // listeners: the canvas, the top bar … (called once per message-loop turn after changes)
    std::vector<std::function<void()>> listeners;
    void changed() { triggerAsyncUpdate(); }

    // ---------------------------------------------------------------- coordinates
    Pt toCanvas(Pt p) const { return { (p.x - viewOffset.x) / viewScale, (p.y - viewOffset.y) / viewScale }; }
    Pt toScreen(Pt p) const { return { p.x * viewScale + viewOffset.x, p.y * viewScale + viewOffset.y }; }
    Pt viewCenterInCanvas() const { return toCanvas({ viewSize.x / 2 - 90, viewSize.y / 3 }); }
    void zoomBy(float factor, Pt anchor);
    void setView(Pt offset, float scale);
    void toggleLock(const juce::String& id);
    // box menu on one box or the whole selection (right-click a selected box): one undo step each
    std::vector<juce::String> menuTargets(const juce::String& id) const;
    void setHighlights(const std::vector<juce::String>& ids, std::optional<juce::String> hex);
    void setLocked(const std::vector<juce::String>& ids, bool on);
    void setHidden(const std::vector<juce::String>& ids, std::optional<bool> in, std::optional<bool> out);      // lock a box where it is on screen (or let it move again)
    void followPins();                            // pan / zoom: locked boxes stay put on screen
    void refreshPins();
    void toggleHideIn(const juce::String& id);
    void toggleHideOut(const juce::String& id);
    std::function<void()> onViewport;
    bool hasContent(Pt c);

    // ---------------------------------------------------------------- editing
    DSPNode* node(const juce::String& id) { return host.node(id); }
    int index(const juce::String& id) const { return patch.index(id); }
    const PatchNode* nodeFor(const juce::String& id) const { int i = patch.index(id); return i < 0 ? nullptr : &patch.nodes[size_t(i)]; }
    void addNode(const std::string& kind, Pt p);
    void beginReplace(const juce::String& id);
    void replaceNode(const juce::String& id, const std::string& kind);
    void duplicate(const juce::String& id);
    void removeSelection();
    void removeNode(const juce::String& id);
    void removeCable(const juce::String& id);
    void select(const juce::String& id);
    void toggleSelected(const juce::String& id);
    void selectIn(Rect r, bool adding);
    void duplicateSelection();
    void clearSelection();
    std::vector<PatchGroup> selectedGroups() const;
    void groupSelection();
    void ungroupSelection();
    void selectGroup(const PatchGroup& g);
    void renameGroup(const juce::String& id, const juce::String& name);
    std::optional<Rect> groupRect(const PatchGroup& g) const;
    void bypassSelection();
    void beginGroupDrag();
    void groupDrag(Pt d);
    void endGroupDrag();
    void nativeDragBegan(const juce::String& id);
    void nativeDragMoved(Pt screenDelta, Pt point);
    void nativeDragEnded();
    void dragMove(const std::set<juce::String>& ids, Pt d);
    void endDragMove();
    void moveNode(const juce::String& id, Pt p);
    void resizeNode(const juce::String& id, std::optional<float> width, std::optional<float> display);
    void toggleBypass(const juce::String& id);
    void updateInsertCandidate(const juce::String& id, Pt screen);
    void finishInsert(const juce::String& id);
    bool allCollapsed() const;
    void toggleCollapseAll();
    void tidy();
    void toggleCollapsed(const juce::String& id);
    void setParam(const juce::String& id, int index, float value, bool linked = true);
    float value(const PatchNode& n, int index, const ModuleSpec& s) const;
    void fire(const juce::String& id, int index) { if (auto* n = node(id)) n->base[size_t(index)] = 1; }
    /// A box's trigger clicked. five braids: its voices' switches (off / on; on again plays the voice).
    void pressTrigger(const juce::String& id, int index);
    bool isModulated(const juce::String& id, int param) const;
    bool isPortConnected(const juce::String& id, int port, bool output) const;
    void setText(const juce::String& id, const juce::String& text);
    static const std::vector<juce::String> highlightColours;
    void setHighlight(const juce::String& id, std::optional<juce::String> hex);
    void setData(const juce::String& id, const std::map<std::string, std::vector<float>>& entries, bool step = true);
    void setData(const juce::String& id, const std::string& key, const std::vector<float>& v, bool step = true) { setData(id, { { key, v } }, step); }
    static const std::set<std::string> patternKinds;
    void clearPattern(const juce::String& id);

    // automation
    bool hasAutomation(const PatchNode& n) const;
    bool isAutomated(const PatchNode& n, int index, const ModuleSpec& s) const;
    bool canAutomate(const ModuleSpec& s) const;
    void startAutoRecord(const juce::String& id);
    void stopAutoRecord(const juce::String& id);
    void clearAutomation(const juce::String& id);

    // cables
    void finishCable(Pt screen);
    int topBox(Pt canvasPoint) const;
    // fm: voices (a loaded sysex bank kept with the patch, else the 32 built-in ones), loading, sysex
    std::pair<juce::String, std::vector<std::pair<juce::String, std::vector<uint8_t>>>> fmVoices(const juce::String& id) const;
    juce::String fmVoiceName(const PatchNode& n) const;
    void loadFMVoice(const juce::String& id, int k);
    bool loadSysex(const juce::String& id, const std::vector<uint8_t>& bytes, const juce::String& fileName);
    void resetFMBank(const juce::String& id);
    // plugin box: installed VST3s, loading one, knob mapping, the editor window, state into the patch
    const std::vector<PluginInfo>& plugins(bool rescan = false);
    PluginNode* pluginNode(const juce::String& id);
    void choosePlugin(const juce::String& id, const PluginInfo* info);
    void mapPluginKnob(const juce::String& id, int k, int param);
    void storePluginState(const juce::String& id);
    Patch withPluginStates(Patch p);
    void openPluginEditor(const juce::String& id);
    void closePluginEditor(const juce::String& id);
    void closeStalePluginEditors();
    void addPluginBox(const PluginInfo& info, Pt at);     // module list ▸ plugins: a box with that plugin in it
    std::optional<juce::String> outletName(const PatchNode& n, int port);   // samplerack / drumsynth pad outlet: the sample (voice)           // the box drawn on top there (index), or -1
    void connect(const juce::String& a, int ap, const juce::String& b, int bp);
    // arrange (ArrangeUI.cpp)
    void setViewParam(const juce::String& id, const std::string& key, float v);      // saved, not an undo step
    void editNodeAndCables(const juce::String& id, std::function<void(PatchNode&, std::vector<PatchCable>&)> body);
    void arrangePreview(const juce::String& id, const juce::File* f, std::optional<Pt> boxPoint, Rect display);
    bool arrangeDrop(const juce::String& id, const juce::Array<juce::File>& files, Pt boxPoint, Rect display);
    bool deleteArrangeClip();
    bool arrangeShortcut(const juce::String& key);      // Ctrl+D A C X V E, Esc: the arrange box clicked last
    void arrangeInsertTrack(const juce::String& id, int t, bool copy, const std::vector<int>* only = nullptr);
    void arrangeDeleteTrack(const juce::String& id, int t);
    void addTakes(ArrangeNode* n, const std::vector<ArrangeTake>& takes);
    // a display dropping files on other boxes (rec's list): set by the canvas
    std::function<bool(std::optional<Pt>, const juce::StringArray&)> fileDropHover;
    std::function<void(const juce::StringArray&, Pt)> fileDrop;
    juce::String dragLabel; Pt dragLabelAt;
    bool pickUpCable(const juce::String& node, int port, Pt point);

    // transport / tempo
    void setTransport(int t) { transport = t; host.transport(t); changed(); }
    bool tempoEditable() const;
    double setTempoValue() const;
    void setTempo(double bpm);
    double bpm() const { return host.clockBPM(); }
    bool externalClock() const { return host.externalClock(); }

    // files
    void newPatch();
    void load(const Patch& p);
    bool openFile(const juce::File& f);
    bool saveFile(const juce::File& f);           // Save As: that file becomes the patch's own
    /// file → Save: writes over the patch's own file; false when it has none (then it's Save As)
    bool save();
    /// file → New: a fresh, untitled patch
    void startUntitled(const Patch& p);
    Patch newPatchContents();
    bool hasUnsavedChanges() const { return !savedJSON || patch.toJSON() != *savedJSON; }
    /// the patch's own file's name; empty while untitled
    juce::String fileName() const { return patchFile == juce::File() ? juce::String() : patchFile.getFileNameWithoutExtension(); }
    juce::File patchFile;
    std::optional<juce::String> savedJSON;      // the patch as last opened / saved (none: never saved)
    void setFile(const juce::File& f);
    void markSaved();
    void setAsDefault();
    void resetDefault();
    void scheduleAutosave();

    // undo
    bool canUndo() const { return history.canUndo() || patch != history.committed; }
    bool canRedo() const { return history.canRedo() && patch == history.committed; }
    void undo();
    void redo();
    void patchChanged();                      // call after editing `patch` directly: an undo step once edits pause

    // audio
    void startAudio();
    void stopAudio();
    void restartAudio();
    void refreshDevices();
    void selectInput(const juce::String& uid);
    void selectOutput(const juce::String& uid);
    float cpuLoad() const { return load_.load(); }

    // buffers, rack pads
    static juce::File samplesFolder();
    bool loadAudio(const juce::File& f, const juce::String& id);
    void loadIntoSelection(const juce::File& f);
    bool loadPads(const juce::String& id, int from, const juce::Array<juce::File>& files);
    void resetPad(const juce::String& id, int k);
    void copyBuffer(const juce::String& src, const juce::String& dst);
    juce::String label(const PatchNode& n) const;
    /// mix / smix: channel k's level and pan rows carry the name of what plays into it (the instrument at the
    /// start of the chain, followed back through effects); other rows as they are
    ParamSpec rowSpec(const PatchNode& n, const ModuleSpec& spec, int i) const;
    std::optional<juce::String> sourceName(const juce::String& into, const std::vector<int>& ports) const;
    void audition(const juce::String& id, double x);

    // browser folders
    void addFolder(const juce::File& f);
    void removeFolder(const juce::File& f);

    // help
    void hoverHelp(const HelpTopic& t, bool inside);

    // colours
    void setLight(bool l);
    /// view > Skin: 0 classic, 1 terminal (remembered)
    void setSkin(int k);
    /// the colours panel's contrast (0...1) and hud's phosphor colour (0xRRGGBB), remembered
    void setInk(double v);
    void setPhosphor(juce::uint32 rgb);
    void coloursChanged() { CustomColours::version++; changed(); }

    // audio callback
    void audioDeviceIOCallbackWithContext(const float* const* in, int numIn, float* const* out, int numOut, int n,
                                          const juce::AudioIODeviceCallbackContext&) override;
    void audioDeviceAboutToStart(juce::AudioIODevice*) override;
    void audioDeviceStopped() override {}

    juce::AudioDeviceManager devices;

private:
    bool spreadingVoices = false;
    void spreadVoices(const juce::String& id, int i, const ModuleSpec& spec, int idx, float from, float to);
    void handleAsyncUpdate() override;
    void timerCallback() override;
    void topologyChanged();
    void followClockInputs();
    void syncLinked(const juce::String& id, int index, float value);
    void followSync(int i, const juce::String& id, const ModuleSpec& s, const std::string& key);
    void rescalePattern(const juce::String& id, const ModuleSpec& s, float from, float to);
    void recordAutomation(const juce::String& id, int index, float value, float previous);
    void autoTick();
    void checkpoint();
    void restore(const Patch& p);
    void restoreBuffers();
    void restoreRacks();
    void watchBuffers();
    void flushBuffersToDisk();
    void copyRackPads(const juce::String& a, const juce::String& b);
    juce::File sampleFile(const juce::String& id) const;
    juce::File padFile(const juce::String& id, int k) const;
    juce::File padNameFile(const juce::String& id, int k) const;
    std::vector<juce::String> audioFileNames(const juce::String& id) const;
    void sampleAppCPU();
    void saveView();

    UndoHistory history;
    bool restoringHistory = false;
    double checkpointAt = 0, autosaveAt = 0, viewSaveAt = 0, analyzeAt = 0;
    juce::String analyzeID;
    std::map<juce::String, Pt> groupDragStart;
    juce::String nativeID; bool nativeGroup = false;
    std::map<juce::String, std::map<int, int>> autoTouched;
    struct RescaleBase { float div; std::vector<float> values; int len; double until; };
    std::map<juce::String, RescaleBase> rescaleBase;
    std::map<juce::String, bool> clockInletPatched;
    std::map<const DSPNode*, int> seenVersion;
    std::set<const DSPNode*> restoredRacks;
    std::map<juce::String, Pt> layoutStart, layoutTarget;
    int layoutStep = -1;
    std::atomic<float> load_ { 0 };
    std::atomic<bool> muteOut { false };
    double lastCPU = -1, lastWall = 0;
    bool wantsAudio = false;
    juce::ThreadPool background { 1 };
    juce::ThreadPool audioJobs { 1 };
    std::atomic<int> audioJob { 0 };
    double nextBufferWatch = 0, nextCPU = 0;
};

} // namespace pn
