/* Keep a request identity across network retries of the same form submission. */
(() => {
  if (window.__sqlRequestsInstalled) return;
  window.__sqlRequestsInstalled = true;
  const originalFetch = window.fetch.bind(window);
  const pending = new Map();
  const fresh = () => crypto.randomUUID();
  function formKey(form) {
    let input = form.querySelector('input[name="request_key"]');
    if (!input) {
      input = document.createElement('input');
      input.type = 'hidden'; input.name = 'request_key'; input.value = fresh();
      form.appendChild(input);
    }
    return input.value;
  }
  document.addEventListener('submit', event => { if (event.target instanceof HTMLFormElement) formKey(event.target); }, true);
  document.addEventListener('reset', event => {
    const input = event.target.querySelector('input[name="request_key"]');
    if (input) setTimeout(() => { input.value = fresh(); }, 0);
  }, true);
  window.fetch = async (resource, options = {}) => {
    const url = new URL(resource instanceof Request ? resource.url : resource, location.href);
    const method = (options.method || (resource instanceof Request ? resource.method : 'GET')).toUpperCase();
    if (url.origin !== location.origin || !['POST','PATCH','PUT','DELETE'].includes(method)) return originalFetch(resource, options);
    const headers = new Headers(options.headers || (resource instanceof Request ? resource.headers : undefined));
    let signature;
    if (options.body instanceof FormData) {
      if (!options.body.get('request_key')) {
        const form = document.querySelector('form[data-sql-form], #paymentForm, #customerForm');
        options.body.set('request_key', form ? formKey(form) : fresh());
      }
      headers.set('Idempotency-Key', options.body.get('request_key'));
    } else {
      signature = method + url.pathname + (typeof options.body === 'string' ? options.body : '');
      if (!pending.has(signature)) pending.set(signature, fresh());
      if (!headers.has('Idempotency-Key')) headers.set('Idempotency-Key', pending.get(signature));
    }
    const response = await originalFetch(resource, { ...options, headers });
    if (response.ok && signature) pending.delete(signature);
    return response;
  };
})();
