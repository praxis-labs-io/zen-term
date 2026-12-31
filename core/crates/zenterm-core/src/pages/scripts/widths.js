// The body of a function that answers the page's scrolling width and its viewport's width. The scrolling element is
// the root in standards mode and the body in quirks mode.
const scroller = document.scrollingElement || document.documentElement;
return [scroller.scrollWidth, scroller.clientWidth];
