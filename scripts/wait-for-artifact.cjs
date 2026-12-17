// Waits until an artifact this run has uploaded is in the list that actions/deploy-pages reads.
//
// deploy-pages looks once, and GitHub can take most of a minute to list what was just uploaded
// (https://github.com/actions/deploy-pages/issues/451).  It asks the service behind
// @actions/artifact, so this asks the same one: the public REST API has a list of its own, which
// can hold the artifact while this one does not.
//
// The service is undocumented.  The question, and how the run and job are read from the token, are
// those of @actions/artifact 2.1.8, which deploy-pages v5.0.1 is built with:
// listArtifactsInternal in its internal/find/list-artifacts, and getBackendIdsFromToken in its
// internal/shared/util.
//
// GitHub gives an action, but not a `run:` step, the address and token this needs, so call it from
// actions/github-script:
//
//   await require('./scripts/wait-for-artifact.cjs')({ core, name: 'github-pages' })
//
// It throws if the artifact is not listed in time, or at once if GitHub refuses the question.

'use strict'

const LIST = '/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts'
const WAIT_SECONDS = 600
const EVERY_SECONDS = 5
const REQUEST_SECONDS = 20

// The service's own names for this run and job, which are in the token's scopes.
function backendIds(token) {
  let scopes
  try {
    scopes = JSON.parse(Buffer.from(token.split('.')[1], 'base64url').toString()).scp.split(' ')
  } catch {
    // The parser's message could quote the token, so it is left out.
    throw new Error('wait-for-artifact: ACTIONS_RUNTIME_TOKEN is not a token with scopes, so GitHub has changed it')
  }
  const [, run, job] = (scopes.find((scope) => scope.startsWith('Actions.Results:')) ?? '').split(':')
  if (!run || !job) {
    throw new Error('wait-for-artifact: ACTIONS_RUNTIME_TOKEN has no Actions.Results scope naming the run and job')
  }
  return { workflow_run_backend_id: run, workflow_job_run_backend_id: job }
}

module.exports = async function waitForArtifact({
  core,
  name,
  env = process.env,
  fetch = globalThis.fetch,
  now = Date.now,
  sleep = (seconds) => new Promise((resolve) => setTimeout(resolve, seconds * 1000)),
}) {
  const { ACTIONS_RUNTIME_TOKEN: token, ACTIONS_RESULTS_URL: address } = env
  if (!token || !address) {
    throw new Error('wait-for-artifact: ACTIONS_RUNTIME_TOKEN or ACTIONS_RESULTS_URL is not set; run this from actions/github-script')
  }
  const url = new URL(LIST, address).href
  const body = JSON.stringify(backendIds(token))
  const started = now()

  for (;;) {
    let seen
    let response
    try {
      response = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
        body,
        signal: AbortSignal.timeout(REQUEST_SECONDS * 1000),
      })
      const text = await response.text()
      if (response.ok) {
        const names = (JSON.parse(text).artifacts ?? []).map((artifact) => artifact.name)
        seen = `it lists ${JSON.stringify(names)}`
        if (names.includes(name)) {
          core.info(`wait-for-artifact: '${name}' was listed after ${Math.round((now() - started) / 1000)}s`)
          return
        }
      } else {
        seen = `it answered ${response.status}: ${text.slice(0, 300)}`
      }
    } catch (error) {
      seen = `it could not be read: ${error.message}${error.cause ? ` (${error.cause.message})` : ''}`
    }
    // Asking again would not change these.  408 and 429 ask to be tried later.
    if (response && response.status >= 400 && response.status < 500 && ![408, 429].includes(response.status)) {
      throw new Error(`wait-for-artifact: ${url} refused the request; ${seen}`)
    }
    if (now() - started >= WAIT_SECONDS * 1000) {
      throw new Error(`wait-for-artifact: '${name}' was not listed at ${url} in ${WAIT_SECONDS}s; at the last look ${seen}`)
    }
    core.info(`wait-for-artifact: '${name}' is not listed yet; ${seen}`)
    await sleep(EVERY_SECONDS)
  }
}
