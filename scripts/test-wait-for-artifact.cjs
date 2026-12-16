// Tests wait-for-artifact.cjs against a stand-in for GitHub's service, and for the clock.

'use strict'

const assert = require('node:assert/strict')
const { test } = require('node:test')
const waitForArtifact = require('./wait-for-artifact.cjs')

const tokenWith = (scp) => `h.${Buffer.from(JSON.stringify({ scp })).toString('base64url')}.s`
const TOKEN = tokenWith('Actions.Other Actions.Results:the-run:the-job')
const listing = (...names) => ({ status: 200, body: JSON.stringify({ artifacts: names.map((name) => ({ name })) }) })

// Gives each answer in turn, and the last one for ever.  An Error is thrown, as fetch does.
async function run(answers, env = { ACTIONS_RUNTIME_TOKEN: TOKEN, ACTIONS_RESULTS_URL: 'https://results.test/' }) {
  const asked = []
  let clock = 0
  let failure
  try {
    await waitForArtifact({
      core: { info() {} },
      name: 'github-pages',
      env,
      now: () => clock * 1000,
      sleep: async (seconds) => void (clock += seconds),
      fetch: async (url, options) => {
        const answer = answers[Math.min(asked.length, answers.length - 1)]
        asked.push({ url, ...options })
        if (answer instanceof Error) throw answer
        return { ok: answer.status === 200, status: answer.status, text: async () => answer.body }
      },
    })
  } catch (error) {
    failure = error.message
  }
  return { asked, clock, failure }
}

test('an artifact already listed is not waited for', async () => {
  const { asked, clock, failure } = await run([listing('site', 'github-pages')])
  assert.equal(failure, undefined)
  assert.equal(clock, 0)
  assert.equal(asked[0].url, 'https://results.test/twirp/github.actions.results.api.v1.ArtifactService/ListArtifacts')
  assert.ok(asked[0].signal instanceof AbortSignal, 'a request that hangs must be given up')
  assert.equal(asked[0].headers.Authorization, `Bearer ${TOKEN}`)
  assert.deepEqual(JSON.parse(asked[0].body), {
    workflow_run_backend_id: 'the-run',
    workflow_job_run_backend_id: 'the-job',
  })
})

test('it asks until the artifact is listed, whatever goes wrong for a moment', async () => {
  const { asked, failure } = await run([
    { status: 200, body: '{}' },
    listing('site', 'github-pages-2'),
    { status: 503, body: 'busy' },
    { status: 429, body: 'slow down' },
    { status: 200, body: '<html>' },
    new TypeError('fetch failed'),
    listing('site', 'github-pages'),
  ])
  assert.equal(failure, undefined)
  assert.equal(asked.length, 7)
})

test('it gives up after ten minutes, and says what it last saw', async () => {
  const { clock, failure } = await run([listing('site')])
  assert.equal(clock, 600)
  assert.match(failure, /'github-pages' was not listed at .* in 600s; at the last look it lists \["site"\]/)
})

test('a refusal ends it at once', async () => {
  const { asked, failure } = await run([{ status: 401, body: 'no' }])
  assert.equal(asked.length, 1)
  assert.match(failure, /refused the request; it answered 401: no/)
})

test('a missing or changed token is named, and never shown', async () => {
  const address = { ACTIONS_RESULTS_URL: 'https://results.test/' }
  for (const [token, said] of [
    [undefined, /is not set; run this from actions\/github-script/],
    ['not-a-token', /is not a token with scopes/],
    // What a parser's message would quote is the decoded text, not the token.
    [`h.${Buffer.from('hidden-text').toString('base64url')}.s`, /^wait-for-artifact: ACTIONS_RUNTIME_TOKEN is not a token with scopes, so GitHub has changed it$/],
    [tokenWith('Actions.Other'), /has no Actions.Results scope/],
  ]) {
    const { asked, failure } = await run([listing('github-pages')], { ...address, ACTIONS_RUNTIME_TOKEN: token })
    assert.equal(asked.length, 0)
    assert.match(failure, said)
    if (token) assert.ok(!failure.includes(token))
  }
})
