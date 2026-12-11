// Swagger UI over the static API's OpenAPI document (`sig api build`). Every operation is a
// GET of a file this site serves, so "Try it out" is on for GET and fetches the file itself.
const root = document.getElementById('swagger-ui');

window.SwaggerUIBundle({
  url: root.dataset.specUrl,
  dom_id: '#swagger-ui',
  deepLinking: true,
  supportedSubmitMethods: ['get'],
});
