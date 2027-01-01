import { keptText, replaceText } from "../kept-file.mjs";

const DEVICE = /^[0-9a-f]{64,200}$/;

/** The phones that allowed alerts, each as the `{ device }` name Apple gave it, kept in `file`. */
export async function openPhones(file) {
  let phones = read(await keptText(file, () => "[]"), file);
  let saving = Promise.resolve();
  const replace = (next) => {
    phones = next;
    const text = JSON.stringify(next);
    const saved = saving.then(() => replaceText(file, text));
    saving = saved.catch(() => {});
    return saved;
  };
  const without = (device) => phones.filter((other) => other.device !== device);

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
