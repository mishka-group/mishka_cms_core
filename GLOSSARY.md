# Glossary

One word for one thing. The words of a tenant are the host's too.

| Word | Meaning |
|---|---|
| Site | a tenant of the CMS; its rows carry `site_id` |
| Master user | a user with no `site_id`: reaches every site, limited by permissions |
| Site user | a user of one site: reads and writes only that site |
| Clock of a site | its time zone (`site.time_zone`): what its times, its "today" and its schedules follow |
| Global record | a row with no `site_id`, seen by every site and written only by a master |
| Runtime | the part that turns rows (pages, layouts, components, error pages) into modules and serves them |
| Artifact | a compiled module or bundle the runtime keeps, so a restart need not build it again |
| Draft | an autosaved copy of a page, layout or error page that nobody sees until it is published |
| Extension | a package that joins the CMS through its web module and Mishka Installer events |
| Provider | a plugin a site picks for one job: mail, captcha, media store or sign-in |
| Surface | the door a request came by, `dashboard` or `api`; the second word of a permission |
| Area | what a permission opens, such as `runtime:page` |
| UI kit | a bundle of components a site installs, upgrades and removes as one |
