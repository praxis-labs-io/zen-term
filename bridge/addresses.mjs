/** The machine in a terminal's address, or null for one on this Mac. */
export function machineOf(address) {
  return address.includes("/") ? address.slice(0, address.indexOf("/")) : null;
}

/**
 * `address` by its machine's name, from `names` by machine ID. A server names a parent on another machine by that machine's
 * ID, and its own rows by the machine's name.
 */
export function addressHere(address, names) {
  const machine = address && machineOf(address);
  if (!names.has(machine)) return address;
  const terminal = address.slice(machine.length + 1);
  return names.get(machine) ? `${names.get(machine)}/${terminal}` : terminal;
}
