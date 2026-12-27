## adversarial: the gemini lane names its models by id

Antigravity renamed its models in `agy models` ("Gemini 4 Neon (Medium)" is now "Gemini Neon (Medium)") and
refuses the old labels, so every unpinned run of the `gemini` lane failed. The default pool and
`ZUVO_MODEL_AGY_DEEP` now use the ids (`gemini-4-hydrogen-medium`, `gemini-4-neon-medium`), which did not
change. The log's effort column reads the level from an id too, and knows `xhigh`. A display name still works
as a pin. Rows in `adversarial.log` written before this carry the old names.
