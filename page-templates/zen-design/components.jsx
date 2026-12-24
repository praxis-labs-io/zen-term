import React, { useState } from "react"
import { motion, AnimatePresence } from "motion/react"
import { ArrowUp, Check } from "lucide-react"

const spring = { type: "spring", stiffness: 520, damping: 38 }

function SendButton({ disabled = false, onClick }) {
  return (
    <motion.button
      type="submit"
      aria-label="Send"
      disabled={disabled}
      onClick={onClick}
      whileTap={{ scale: 0.92 }}
      animate={{ opacity: disabled ? 0.4 : 1 }}
      transition={spring}
      style={{ display: "grid", placeItems: "center", width: 32, height: 32, padding: 0, border: 0, borderRadius: 999, background: "var(--c-accent)", color: "var(--c-on-accent)", cursor: disabled ? "default" : "pointer" }}
    >
      <ArrowUp size={16} aria-hidden />
    </motion.button>
  )
}

function MessageField({ onSend }) {
  const [text, setText] = useState("")
  const submit = event => {
    event.preventDefault()
    if (!text.trim()) return
    onSend?.(text.trim())
    setText("")
  }
  return (
    <form onSubmit={submit} style={{ display: "flex", alignItems: "center", gap: 8, width: 300, padding: 5, paddingLeft: 16, borderRadius: 999, border: "1px solid var(--c-border)", background: "var(--c-surface)" }}>
      <input
        aria-label="Message"
        placeholder="Write a message"
        value={text}
        onChange={event => setText(event.target.value)}
        style={{ flex: 1, minWidth: 0, padding: 0, border: 0, outline: "none", background: "transparent", color: "var(--c-ink)", font: "inherit" }}
      />
      <SendButton disabled={!text.trim()} />
    </form>
  )
}

function MessageCard() {
  const [sent, setSent] = useState(null)
  return (
    <motion.section
      initial={{ opacity: 0, y: 12 }}
      animate={{ opacity: 1, y: 0 }}
      transition={spring}
      style={{ display: "grid", gap: 16, padding: 20, borderRadius: 20, border: "1px solid var(--c-border)", background: "var(--c-surface)" }}
    >
      <strong>New message</strong>
      <MessageField onSend={setSent} />
      <div style={{ height: 20, color: "var(--c-muted)", fontSize: 13 }}>
        <AnimatePresence mode="wait">
          {sent && (
            <motion.span key={sent} initial={{ opacity: 0, y: 4 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} style={{ display: "flex", alignItems: "center", gap: 6 }}>
              <Check size={14} aria-hidden /> Sent: {sent}
            </motion.span>
          )}
        </AnimatePresence>
      </div>
    </motion.section>
  )
}

window.designComponents = [
  { id: "send-button", name: "Send button", tier: "atoms", Component: SendButton },
  { id: "message-field", name: "Message field", tier: "molecules", Component: MessageField },
  { id: "message-card", name: "Message card", tier: "organisms", Component: MessageCard },
]
