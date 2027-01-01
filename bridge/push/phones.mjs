import { createHash } from "node:crypto";
import { keptText, replaceText } from "../kept-file.mjs";

const DEVICE = /^[0-9a-f]{64,200}$/;

/**
 * The phones that allowed alerts, each as the `{ device }` name Apple gave it, kept in `file`. One that was let in with
 * another `token` than this one is forgotten.
 */
export async function openPhones(file, token) {
  const pairing = createHash("sha256").update(token).digest("hex");
  const text = await keptText(file, () => "[]");
  let phones = read(text, file).filter((phone) => phone.pairing === undefined || phone.pairing === pairing).map(({ device }) => ({ device }));
  let saving = Promise.resolve();
  const replace = (next) => {
    phones = next;
    const saved = saving.then(() => replaceText(file, textOf(next)));
    saving = saved.catch(() => {});
    return saved;
  };
  const textOf = (list) => JSON.stringify(list.map(({ device }) => ({ device, pairing })));
  const without = (device) => phones.filter((other) => other.device !== device);
  if (textOf(phones) !== text) await replace(phones);

  return {
    all: () => phones,
    /** Answers whether the phone is new. Throws on one that Apple did not name. */
    async add(phone) {
      if (!isPhone(phone)) throw new Error("That is not a name Apple gives a phone");
      const others = without(phone.device);
      const isNew = others.length === phones.length;
      await replace([...others, { device: phone.device }]);
      return isNew;
    },
    remove: ({ device }) => replace(without(device)),
  };
}

function isPhone(phone) {
  return typeof phone?.device === "string" && DEVICE.test(phone.device);
}

// A list kept by an earlier bridge can also hold a browser's registration, which nothing sends to any more.
function read(text, file) {
  try {
    const phones = JSON.parse(text);
    if (Array.isArray(phones)) return phones.filter(isPhone);
  } catch {}
  throw new Error(`${file} is unreadable. Delete it, start again, and open the app on the phone again.`);
}
