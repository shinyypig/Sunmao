// Watches the clipboard for invitations to meetings and offers a button in the
// menu bar. It opens the meeting app, or the browser if that does not work.

const MINUTE = 60 * 1000;
// Invitations are short; a long text is something else that mentions a link.
const LONGEST_INVITATION = 5000;
// For an invitation that says when a meeting starts, but not when it ends.
const USUAL_LENGTH = 60 * MINUTE;
// Timers may stand still while the Mac sleeps, so look again now and then.
const LONGEST_WAIT = 10 * MINUTE;

// Only addresses that lead into a meeting, not to recordings or other pages.
const LINKS = [
  /https:\/\/(?:meeting\.tencent|voovmeeting)\.com\/(?:dm|p|s)\/[\w-]+/i,
  /https:\/\/vc\.(?:feishu\.cn|larksuite\.com)\/j\/\d+/i,
  /https:\/\/(?:[\w-]+\.)?zoom\.us\/j\/\d+(?:\?pwd=[\w.-]+)?/i,
];
// The number is only in the text; the link has another code.
const TENCENT_NUMBER = /(?:腾讯会议|会议号|会议\s*ID|Meeting ID)\s*[:：]\s*(\d[\d -]{7,14}\d)/i;
const TOPIC = /(?:会议主题|主题|Meeting Topic|Topic)\s*[:：]\s*(.+)/i;
// 2026/12/25 20:00-21:00 (GMT+08:00). Not the second date of a repeating
// meeting, 2026/12/25-2027/01/25 09:00, whose next time is not in the text.
const TIME =
  /(?<![-–~至]\s*)(?<!\d)(\d{4})[/.年-](\d{1,2})[/.月-](\d{1,2})日?\s*(?:[(（][^)）\n]*[)）]\s*)?(\d{1,2}):(\d{2})(?:\s*[-–~至]\s*(\d{1,2}):(\d{2}))?(?:\s*[(（](?:GMT|UTC)([+-])(\d{1,2}):?(\d{2})?[)）])?/;

function parse(text) {
  if (text.length > LONGEST_INVITATION) return null;
  const url = LINKS.map((link) => text.match(link)?.[0]).find(Boolean);
  if (!url) return null;
  return { url, app: appLink(url, text), topic: text.match(TOPIC)?.[1].trim().slice(0, 60) ?? "", ...parseTime(text) };
}

/**
 * The address that opens the meeting in its app, the same as the web page of the
 * service uses. Undefined if the text does not have what it takes.
 */
function appLink(url, text) {
  if (url.includes("zoom.us/")) {
    const [, number, password] = url.match(/\/j\/(\d+)(?:\?pwd=(.+))?/) ?? [];
    return `zoommtg://zoom.us/join?action=join&confno=${number}` + (password ? `&pwd=${password}` : "");
  }
  if (url.includes("/j/")) return `lark://client/videochat/meetingno/join?no=${url.split("/").pop()}`;
  const number = text.match(TENCENT_NUMBER)?.[1].replace(/\D/g, "");
  return number && `wemeet://page/inmeeting?meeting_code=${number}`;
}

function parseTime(text) {
  const match = text.match(TIME);
  if (!match) return {};
  const [year, month, day, hour, minute] = match.slice(1, 6).map(Number);
  const at = (h, m) => {
    if (!match[8]) return new Date(year, month - 1, day, h, m).getTime();
    const offset = (Number(match[9]) * 60 + Number(match[10] ?? 0)) * (match[8] === "-" ? -1 : 1);
    return Date.UTC(year, month - 1, day, h, m) - offset * MINUTE;
  };
  const start = at(hour, minute);
  if (match[6] === undefined) return { start, end: start + USUAL_LENGTH };
  const end = at(Number(match[6]), Number(match[7]));
  return { start, end: end > start ? end : end + 24 * 60 * MINUTE };
}

// {url, app?, topic, start?, end?, copied}. Stored, so that a meeting of tomorrow is
// still known after a restart.
let meetings = sunmao.storage.get("meetings") ?? [];
let item = null;
let timer = null;

/** When the button of a meeting shows, as [from, to]. */
function spans({ copied, start, end }) {
  const minutes = sunmao.settings.get("minutes") * MINUTE;
  const spans = [[copied, copied + minutes]];
  if (start !== undefined) spans.push([start - minutes, end]);
  return spans;
}

function refresh() {
  const now = Date.now();
  const ahead = meetings.filter((meeting) => spans(meeting).some(([, to]) => to > now));
  if (ahead.length !== meetings.length) save(ahead);

  // The one copied last comes first.
  show(meetings.filter((meeting) => spans(meeting).some(([from, to]) => from <= now && now < to)).reverse());

  clearTimeout(timer);
  const next = Math.min(...meetings.flatMap(spans).flat().filter((time) => time > now));
  if (next !== Infinity) timer = setTimeout(refresh, Math.min(next - now, LONGEST_WAIT));
}

function save(changed) {
  meetings = changed;
  sunmao.storage.set("meetings", meetings);
}

function show(offered) {
  // Made anew each time: whether a click joins or opens a menu cannot be changed.
  item?.remove();
  item = null;
  if (offered.length === 0) return;
  const [first] = offered;
  item = sunmao.ui.statusItem({
    symbol: "video.fill",
    title: offered.length > 1 ? String(offered.length) : label(first),
    menu: offered.length > 1
      ? offered.map((meeting) => ({
          title: [label(meeting), meeting.topic].filter(Boolean).join("  "),
          onClick: () => join(meeting),
        }))
      : undefined,
    onClick: () => join(first),
  });
}

function label({ start }) {
  if (start === undefined) return sunmao.translate("Join");
  const time = new Date(start).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  return sunmao.translate("Join {time}", { time });
}

async function open({ url, app }) {
  if (app) {
    try {
      return await sunmao.apps.open(app);
    } catch (error) {
      console.info("opening the browser instead of the app:", error.message);
    }
  }
  await sunmao.apps.open(url);
}

async function join(meeting) {
  try {
    await open(meeting);
  } catch (error) {
    // Keeps the button, for another try.
    console.warn("could not open the meeting:", error.message);
    sunmao.ui.hud(sunmao.translate("could not open the meeting: {reason}", { reason: error.userMessage ?? error.message }));
    return;
  }
  save(meetings.filter(({ url }) => url !== meeting.url));
  refresh();
}

sunmao.clipboard.onChange(async ({ types }) => {
  if (!types.includes("text")) return;
  const text = await sunmao.clipboard.readText();
  const meeting = text && parse(text);
  if (!meeting) return;
  save([...meetings.filter(({ url }) => url !== meeting.url), { ...meeting, copied: Date.now() }]);
  refresh();
});

sunmao.settings.onChange("minutes", refresh);
refresh();
