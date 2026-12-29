use crate::frame::Frame;
use std::collections::VecDeque;
use std::sync::{Condvar, Mutex, PoisonError};
use std::time::Duration;

pub(crate) enum Item {
    Frame { frame: Frame, epoch: u64 },
    LinkDown,
    LinkUp,
    Wake,
}

// One consumer's ordered inbox: an attachment's or an event subscription's.
pub(crate) struct Stream {
    pub id: u64,
    queue: Mutex<VecDeque<Item>>,
    ready: Condvar,
}

impl Stream {
    pub fn new(id: u64) -> Self {
        Self {
            id,
            queue: Mutex::default(),
            ready: Condvar::new(),
        }
    }

    pub fn push(&self, item: Item) {
        self.queue
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .push_back(item);
        self.ready.notify_one();
    }

    pub fn pop(&self, timeout: Option<Duration>) -> Option<Item> {
        let queue = self.queue.lock().unwrap_or_else(PoisonError::into_inner);
        let mut queue = match timeout {
            None => self
                .ready
                .wait_while(queue, |queue| queue.is_empty())
                .unwrap_or_else(PoisonError::into_inner),
            Some(timeout) => {
                self.ready
                    .wait_timeout_while(queue, timeout, |queue| queue.is_empty())
                    .unwrap_or_else(PoisonError::into_inner)
                    .0
            }
        };
        queue.pop_front()
    }
}
