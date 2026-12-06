// Inspect the page the user sees. A normal site page can return before its media and ads finish loading.
window.missavSiteAccess = site => {
  const visible = el => el.getClientRects().length && getComputedStyle(el).visibility === "visible";
  const content = site === "hanime1"
    ? "#home-rows-wrapper, .video-details-wrapper, #player-div-wrapper, video#player, .content-padding-new, .home-rows-videos-wrapper"
    : "video, .plyr, .video-js, .jwplayer, [data-player], #player, .thumbnail, main a[href] img, form input[type=search]";
  const onSitePage = !!document.querySelector(content);
  const challenge = [...document.querySelectorAll("#challenge-stage, #challenge-running, #challenge-form")].some(visible);
  const dialogs = document.querySelectorAll('dialog[open], [role="dialog"], .fixed.inset-0, .modal.show, .modal.in');
  if (challenge || [...dialogs].some(el => visible(el) &&
      /\b18\b|18\s*[歲岁]|age verification|verify|验证|驗證|年齢|年龄|年齡/i.test(el.textContent)) ||
      (!onSitePage && /^(just a moment|请稍候|請稍候)/i.test(document.title))) return "gate";
  return onSitePage ? "content" : "pending";
};
