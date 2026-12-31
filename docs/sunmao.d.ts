// The whole host API in one file, for editors and for whoever writes a plugin.
// Details, errors and limits are in api/<namespace>.md.
//
// Check a plugin against it with: node Scripts/check-plugins.js <folder>

/** Undoes what the function that returned it did. Calling it twice is fine. */
type Undo = () => void;

/** In points, origin at the top left of the main display, y pointing down. */
interface Point { x: number; y: number }
interface Frame { x: number; y: number; width: number; height: number }

/** Stands for an image kept by the host. Valid until the plugin reloads. */
interface SunmaoImage {
  readonly type: "image";
  readonly id: string;
  /** In pixels. */
  readonly width: number;
  readonly height: number;
  /** Pixels per point. */
  readonly scale: number;
}

/** Modifiers and a key joined by `+`: `"cmd+shift+2"`, `"ctrl+alt+left"`, `"f5"`. */
type KeyCombo = string;

type Json = string | number | boolean | null | Json[] | { [key: string]: Json };

/** Always available. */
interface SunmaoSettings {
  /** Throws for a key that the manifest does not declare. */
  get(key: string): any;
  /** Without secrets. */
  all(): { [key: string]: any };
  set(key: string, value: boolean | number | string | string[]): void;
  onChange(key: string, callback: (value: any) => void): Undo;
  /** `value` is missing for secrets. */
  onChange(callback: (key: string, value?: any) => void): Undo;
  /** Keeps `callback` on the combo in a `hotkey` setting. Needs `hotkey`. */
  bindHotkey(key: string, callback: () => void): Undo;
}

/** Always available. Kept until the plugin is removed. */
interface SunmaoStorage {
  get(key: string): any;
  /** `value` must be JSON-serializable and not null. */
  set(key: string, value: any): void;
  remove(key: string): void;
  keys(): string[];
}

/** Always available. */
interface SunmaoImages {
  /** Never overwrites. Resolves with the path. */
  save(image: SunmaoImage, options?: {
    directory?: "desktop" | "downloads" | "pictures";
    /** Without extension. */
    name?: string;
    format?: "png" | "jpeg";
  }): Promise<string>;
  release(image: SunmaoImage): void;
}

/** Permission `apps`. */
interface SunmaoApp {
  name: string;
  bundleId: string | null;
  pid: number;
  active: boolean;
  hidden: boolean;
}
interface SunmaoApps {
  frontmost(): SunmaoApp | null;
  /** Running apps that show in the Dock. */
  list(): SunmaoApp[];
  /** Brings an app to the front, starting it if necessary. */
  activate(bundleId: string): Promise<SunmaoApp>;
  /** Returns whether there was something to hide. */
  hide(bundleId: string): boolean;
  /** Called with the app that has just come to the front. */
  onActivate(callback: (app: SunmaoApp) => void): Undo;
  /**
   * Opens a web page in the browser if its host is in the manifest's `hosts`, or
   * an address of an app if it is in `links`. Rejects with code `no-app`.
   */
  open(url: string): Promise<void>;
}

/** Permission `bluetooth`. */
interface BluetoothDevice {
  readonly id: string;
  name: string;
  connected: boolean;
  /** The Mac's sound goes there. */
  output: boolean;
  /** In percent, null if macOS does not know it. */
  battery: number | null;
}
/** Sees only paired devices with a service in the manifest's `bluetooth`. */
interface SunmaoBluetooth {
  devices(): Promise<BluetoothDevice[]>;
  /** When a device connects or disconnects, or the sound goes elsewhere. */
  onChange(callback: () => void): Undo;
  /** Connects if needed, and sends the Mac's sound there. Rejects with code `unreachable`. */
  connect(id: string): Promise<void>;
  disconnect(id: string): Promise<void>;
  /** Opens a channel of bytes to a service. Resolves with its number. */
  open(id: string, options: {
    /** The UUID, as in the manifest. */
    service: string;
    /** In pieces of any length. */
    onData: (bytes: number[]) => void;
    /** When it was not closed with `close`. */
    onClose?: () => void;
  }): Promise<number>;
  /** Throws if the channel is closed. */
  send(channel: number, bytes: number[]): void;
  close(channel: number): void;
}

/** Permission `clipboard`; for `writeText` and `writeImage` alone, `clipboardWrite`. */
interface Clip {
  id: string;
  kind: "text" | "image" | "files";
  text: string;
  files?: string[];
  width?: number;
  height?: number;
  bytes: number;
  /** Equal for equal contents. */
  hash: string;
  app: string | null;
  bundleId: string | null;
}
interface SunmaoClipboard {
  readText(): Promise<string | null>;
  writeText(text: string): void;
  readImage(): Promise<SunmaoImage | null>;
  writeImage(image: SunmaoImage): void;
  /** Not called for the plugin's own writes, nor for what is marked as secret. */
  onChange(callback: (change: { types: ("text" | "image" | "files")[] }) => void): Undo;
  /** Keeps the contents with their formatting as a file of the plugin. */
  capture(): Promise<Clip | null>;
  /** Several clips must be all texts or all files. */
  restore(clipId: string | string[], options?: { plain?: boolean }): void;
  clipImage(clipId: string): SunmaoImage;
  /** Deletes all other clips. */
  keepClips(clipIds: string[]): void;
}

/** Permission `gesture`. */
interface SwipeEvent extends Point {
  fingers: number;
  direction: "left" | "right" | "up" | "down";
}
interface SunmaoGesture {
  onTap(options: {
    /** 1 to 5, default 3. */
    fingers?: number;
    count?: 1 | 2;
    /** Seconds, default 0.7. */
    maxDuration?: number;
    /** Millimetres, default 8. */
    maxMovement?: number;
    /** Like a click: pressing counts, tapping only with "Tap to click" on. Needs Accessibility and `count` 1. Default false. */
    press?: boolean;
  }, callback: (event: Point & { fingers: number }) => void): Undo;
  /** Called when the fingers have lifted. */
  onSwipe(options: {
    /** 2 to 5, default 2. */
    fingers?: number;
    /** Millimetres, default 15. */
    minDistance?: number;
    /** What lifting now would do; `direction` is null for nothing. */
    onUpdate?: (event: Point & { fingers: number; direction: SwipeEvent["direction"] | null }) => void;
  }, callback: (event: SwipeEvent) => void): Undo;
}

/** Permission `hotkey`. Prefer `sunmao.settings.bindHotkey`. */
interface SunmaoHotkey {
  register(combo: KeyCombo, callback: () => void): Undo;
}

/** Permission `http`. Only hosts in the manifest's `hosts`. */
interface SunmaoHttp {
  request(url: string, options?: {
    method?: string;
    headers?: { [name: string]: string };
    /** Objects and arrays are sent as JSON. */
    body?: string | object;
    /** Seconds, default 30. */
    timeout?: number;
  }): Promise<{
    status: number;
    ok: boolean;
    /** Names in lower case. */
    headers: { [name: string]: string };
    text: string;
    /** The parsed body, or null if it is not JSON. */
    json: any;
  }>;
}

/** Permission `input`. */
type MouseButton = "left" | "right" | "middle";
interface SunmaoInput {
  /** At the pointer unless x and y are given. */
  click(options?: { button?: MouseButton; count?: number; x?: number; y?: number }): void;
  mouseDown(options?: { button?: MouseButton; x?: number; y?: number }): void;
  mouseUp(options?: { button?: MouseButton; x?: number; y?: number }): void;
  moveTo(x: number, y: number): void;
  /** In lines. */
  scroll(options: { dx?: number; dy?: number }): void;
  position(): Point;
  key(combo: KeyCombo): void;
  keyDown(combo: KeyCombo): void;
  keyUp(combo: KeyCombo): void;
  type(text: string): void;
}

/** Permission `notify`. */
interface SunmaoNotify {
  show(options: { title?: string; body?: string; sound?: boolean }): Promise<void>;
}

/** Permission `ocr`. Runs on this Mac. */
interface SunmaoOcr {
  /** Frames of the lines are in pixels of the image. */
  recognize(image: SunmaoImage, options?: { languages?: string[] }): Promise<{
    text: string;
    lines: ({ text: string } & Frame)[];
  }>;
}

interface SunmaoInputSourceInfo {
  id: string;
  /** What the input menu shows. */
  name: string;
  /** Main language, such as "en" or "zh-Hans". */
  language: string | null;
}

/** Permission `inputSource`. The keyboard layout or input method in use. */
interface SunmaoInputSource {
  current(): SunmaoInputSourceInfo | null;
  /** Those the user has turned on. */
  list(): SunmaoInputSourceInfo[];
  select(id: string): Promise<SunmaoInputSourceInfo>;
  /** Called for every change, also those made with `select`. */
  onChange(callback: (source: SunmaoInputSourceInfo) => void): Undo;
}

/** Permission `power`. */
interface SunmaoPower {
  /** Until released, for `duration` seconds at most, or until the plugin unloads. */
  keepAwake(options?: {
    /** Keep the screen on too. Default true. */
    display?: boolean;
    duration?: number;
  }): Undo;
}

/** Permission `screenshot`; for `fullScreen` and `region`, `screen`. Null when the user cancels. */
interface SunmaoScreenshot {
  /** The complete interface, with annotations. Doing `action` is up to the plugin. */
  capture(options?: { shadow?: boolean }): Promise<{ action: "copy" | "save"; image: SunmaoImage } | null>;
  /** Choosing a window, a rectangle or a display, nothing more. */
  select(options?: { shadow?: boolean }): Promise<SunmaoImage | null>;
  selectRegion(): Promise<SunmaoImage | null>;
  selectWindow(): Promise<SunmaoImage | null>;
  fullScreen(options?: { display?: number }): Promise<SunmaoImage>;
  region(frame: Frame): Promise<SunmaoImage>;
}

/** Permission `selection`. */
interface SunmaoSelection {
  /** The text selected in the app in front. */
  text(options?: {
    /** Press Command-C if the app does not tell; the clipboard is put back. Default true. */
    copy?: boolean;
  }): Promise<string | null>;
}

/** Permission `ui`. */
interface PickItem { title: string; subtitle?: string; value?: any }
interface ShelfCard {
  id: string;
  kind: "text" | "image" | "files";
  text?: string;
  length?: number;
  imageText?: string;
  files?: string[];
  clip?: string;
  width?: number;
  height?: number;
  app?: string | null;
  bundleId?: string | null;
  /** As from `Date.now()`. */
  date?: number;
  pinned?: boolean;
}
interface ShelfChoice { ids: string[]; plain: boolean }
/** Either a title, or `separator: true` alone. */
interface MenuEntry {
  title?: string;
  onClick?: () => void;
  checked?: boolean;
  separator?: boolean;
  /** Makes the entry a heading, with this on the right. */
  detail?: string;
  detailSymbol?: string;
  /** Instead of all others: segments, of which one is checked. */
  choices?: { title: string; symbol: string; checked?: boolean; onClick?: () => void }[];
  /** Makes the entry a line that unfolds, and shows the checked tile. `curve` is from -1 to 1. */
  tiles?: { title: string; checked?: boolean; curve?: number[]; onClick?: () => void }[];
  /** Below the tiles. */
  switches?: { title: string; checked?: boolean; onClick?: () => void }[];
}
interface SunmaoUI {
  /** A short message near the bottom of the screen. */
  hud(text: string, options?: { duration?: number; symbol?: string }): void;
  /** `level` is in percent, shown as a ring. */
  card(options: { title: string; subtitle?: string; symbol?: string; level?: number; duration?: number }): void;
  /** A searchable list. Null when cancelled. */
  pick(options: { items: PickItem[]; placeholder?: string }): Promise<PickItem | null>;
  /** Cards along the bottom of the screen. Called while open, it closes. */
  shelf(options: {
    items: ShelfCard[];
    placeholder?: string;
    /** Lets the shelf stay open; gets the choices made meanwhile. */
    onChoose?: (choice: ShelfChoice) => void;
    onPin?: (id: string, pinned: boolean) => void;
    onRemove?: (id: string) => void;
    onClear?: () => void;
  }): Promise<ShelfChoice | null>;
  updateShelf(items: ShelfCard[]): void;
  /** The system's magnifier. Null when cancelled. */
  pickColor(): Promise<{ hex: string; red: number; green: number; blue: number } | null>;
  /** Floats an image above everything. */
  pin(image: SunmaoImage, options?: Point): { close(): void };
  /** `symbol` is the name of an SF Symbol. */
  statusItem(options: { title?: string; symbol?: string; menu?: MenuEntry[]; onClick?: () => void }): {
    /** What is left out stays, null removes it. */
    update(changes: { title?: string | null; symbol?: string | null; menu?: MenuEntry[] | null }): void;
    remove(): void;
  };
}

/** Permission `window`. */
interface SunmaoWindow {
  id: number;
  app: string;
  bundleId: string | null;
  pid: number;
  title: string;
  frame: Frame;
}
type WindowOrId = SunmaoWindow | number;
interface SunmaoWindows {
  focused(): SunmaoWindow | null;
  /** On screen, front to back. */
  list(): SunmaoWindow[];
  at(x: number, y: number): (SunmaoWindow & { titleBar: boolean }) | null;
  setFrame(window: WindowOrId, frame: Frame): void;
  /** `duration` in seconds, default 0.2. */
  animate(window: WindowOrId, frame: Frame, options?: { duration?: number }): Promise<void>;
  /** Shows where a window is about to go; null takes it away. */
  preview(frame: Frame | null, options?: { from?: Frame; symbol?: string }): void;
  minimize(window: WindowOrId): void;
  focus(window: WindowOrId): void;
  /** `visibleFrame` is without the menu bar and the Dock. */
  screens(): { index: number; main: boolean; frame: Frame; visibleFrame: Frame }[];
}

declare const sunmao: {
  readonly apiVersion: number;
  /** The language of the interface. Plugins reload when it changes. */
  readonly language: "en" | "zh-Hans";
  /**
   * The text in the current language, from the plugin's `locales/<language>.json`;
   * unchanged without a translation. `{name}` is replaced by the value of that name.
   */
  translate(text: string, values?: { [name: string]: string | number }): string;
  readonly plugin: { readonly id: string; readonly name: string; readonly version: string };
  readonly apps: SunmaoApps;
  readonly bluetooth: SunmaoBluetooth;
  readonly clipboard: SunmaoClipboard;
  readonly gesture: SunmaoGesture;
  readonly hotkey: SunmaoHotkey;
  readonly http: SunmaoHttp;
  readonly image: SunmaoImages;
  readonly input: SunmaoInput;
  readonly inputSource: SunmaoInputSource;
  readonly notify: SunmaoNotify;
  readonly ocr: SunmaoOcr;
  readonly power: SunmaoPower;
  readonly screenshot: SunmaoScreenshot;
  readonly selection: SunmaoSelection;
  readonly settings: SunmaoSettings;
  readonly storage: SunmaoStorage;
  readonly ui: SunmaoUI;
  readonly window: SunmaoWindows;
};

/** Goes to the plugin's log. */
declare const console: {
  debug(...values: any[]): void;
  log(...values: any[]): void;
  info(...values: any[]): void;
  warn(...values: any[]): void;
  error(...values: any[]): void;
};
declare function setTimeout(callback: (...none: any[]) => void, milliseconds?: number): number;
declare function setInterval(callback: (...none: any[]) => void, milliseconds: number): number;
declare function clearTimeout(id: number | null | undefined): void;
declare function clearInterval(id: number | null | undefined): void;

/** What errors thrown by `sunmao` have besides `message`, which is always English. */
interface Error {
  /** In the user's language where there is a translation, for showing. */
  userMessage?: string;
  /** Only for errors to expect in ordinary use. Never changes. */
  code?: "accessibility-missing" | "screen-recording-missing" | "busy" | "clip-missing" | "clipboard-denied" | "keychain" | "no-app" | "bluetooth-missing" | "unreachable";
}
