const preview = document.querySelector(".tile");
preview.addEventListener("click", () => {
  preview.setAttribute("aria-expanded", String(preview.getAttribute("aria-expanded") !== "true"));
});
