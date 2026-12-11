// Swagger UI over the spec rendered at build time. There is no API host while Fly.io is
// dormant, so "Try it out" is switched off: the page documents the API, it cannot call it.
const root = document.getElementById('swagger-ui');

window.SwaggerUIBundle({
  url: root.dataset.specUrl,
  dom_id: '#swagger-ui',
  deepLinking: true,
  supportedSubmitMethods: [],
});
