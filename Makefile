# Local entry points, independent of the release and CI recipes.
.DEFAULT_GOAL := fast
.PHONY: fast help test check ui rollback

fast help test check ui rollback:
	@python3 -B tools/dev/run.py $@
