'use strict';

const path = require('node:path');
const { pathToFileURL } = require('node:url');

schedule(async () => {
	const corePath = path.resolve(__dirname, 'danger-core.mjs');
	const {
		evaluatePr,
		resolveDangerConfig,
	} = await import(pathToFileURL(corePath).href);

	const repoFullName = danger.github?.pr?.base?.repo?.full_name;
	const config = resolveDangerConfig(repoFullName);

	evaluatePr(
		{
			pr: danger.github.pr,
			git: danger.git,
			config,
		},
		{ fail, warn, message }
	);
});
