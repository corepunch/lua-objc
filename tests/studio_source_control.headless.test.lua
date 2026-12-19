local t = require("TestKit")
local xml = require("ui.xml")

local base = {
	actions = {}, message = "", placeholder = "Checkpoint message", status = "Ready",
	branches = {{name = "main", current = true}, {name = "feature/save", current = false}}, branchName = "main",
	history = {{id = "abcdef1234567890", summary = "Add home screen", detail = "abcdef1 · just now", icon = "smallcircle.filled.circle.fill"}},
	selected = {id = "abcdef1234567890", summary = "Add home screen", author = "Luapp", date = "Dec 13, 2026",
		files = {{path = "Controller.lua", status = "modified", detail = "modified", oldContent = "return {}\n", newContent = "return { ready = true }\n"}}},
	checkpointFiles = {{path = "Controller.lua", detail = "modified"}},
	remote = {branch = "main", relation = "remote", behind = 1, files = {
		{path = "views/Home.etlua", status = "modified", detail = "modified", oldContent = "<Label />", newContent = "<Label text=\"Hi\" />"},
	}}, incomingFiles = {{path = "views/Home.etlua", detail = "modified"}},
	remoteStatus = "GitHub has 1 incoming commit. Review the files before applying.",
	canApplyRemote = true, canPreserveRemote = false, busy = false,
}

local panel = xml.describeFile("apps/studio/views/panels/Git.etlua", base).source
for _, action in ipairs({"commitProject", "createBranch", "switchBranch_main", "switchBranch_feature/save",
	"restoreCheckpoint_abcdef1234567890", "fetchGitHub", "applyRemote", "preserveRemote", "showGitHub"}) do
	t.expect(panel:find('action="' .. action .. '"', 1, true), "source control renders " .. action)
end
t.expect(panel:find('onSelect="selectCommit"', 1, true), "history selection opens checkpoint inspection")
t.expect(panel:find("checkpointDiff1", 1, true), "local checkpoint selection displays source changes")
t.expect(panel:find("incomingDiff1", 1, true), "GitHub review displays incoming source changes")
t.expect(panel:find('editable="false"', 1, true), "reviewed source is read-only")
t.expect(panel:find("does not run", 1, true), "the review explains downloaded code is never run")
t.expect(panel:find("Apply reviewed source…", 1, true), "incoming changes require an explicit apply action")

local cloneSheet = xml.describeFile("apps/studio/views/sheets/Clone.etlua", {
	owner="octocat", repository="demo", branch="main", projectName="", message="",
	busy=false, githubLogin="", review={branch="main",shortId="abc1234",summary="Starter"},
	reviewFiles={{id="init.lua",path="init.lua",detail="Added"}},
	selectedFile={path="init.lua"}, source="return {}\n", binary=false, language="lua", actions={},
}).source
for _, action in ipairs({"signInCloneGitHub", "editCloneOwner", "editCloneRepository", "editCloneBranch",
	"editCloneProjectName", "reviewClone", "selectCloneReviewFile", "confirmClone"}) do
	t.expect(cloneSheet:find('action="' .. action .. '"', 1, true)
		or cloneSheet:find('onChange="' .. action .. '"', 1, true)
		or cloneSheet:find('onSelect="' .. action .. '"', 1, true), "clone review renders " .. action)
end
t.expect(cloneSheet:find('id="cloneSource"', 1, true) and cloneSheet:find("Review · main · abc1234", 1, true),
	"clone source and pinned commit are shown before confirmation")
t.expect(cloneSheet:find("not run during review", 1, true), "inspecting a clone does not execute its downloaded source")
t.expect(cloneSheet:find('id="cloneAndRun"', 1, true), "the final clone action clearly says it will run the source")
local empty = xml.describeFile("apps/studio/views/sections/EmptyWorkspace.etlua", {
	projects={}, status="", phone=true, promptDraft="", projectNameDraft="", actions={},
}).source
t.expect(empty:find('action="showClone"', 1, true), "All Projects can clone when there are no local projects")
local projectPanel = xml.describeFile("apps/studio/views/panels/Projects.etlua", {
	projectRows={}, projects={}, actions={}, current=nil, iconChoices={},
}).source
t.expect(projectPanel:find('id="cloneGitHubProject"', 1, true), "iPad project navigation exposes clone from GitHub")

local mergeData = {
	message="", status="Ready", branches={}, branchName="main", history={}, selected=nil,
	remote={branch="main",relation="diverged",files={}}, incomingFiles={},
	remoteStatus="Both sides have commits.", canApplyRemote=false, canPreserveRemote=true,
	canReviewMerge=true, busy=false, merge={branch="main"}, mergeRemaining=1, mergeReady=false,
	mergeFiles={
		{id="views/Home.etlua",path="views/Home.etlua",status="M",detail="M",content="<Label />",conflict=false},
		{id="Model.lua",path="Model.lua",status="C",detail="Needs a choice",conflict=true,
			base="return { count = 0 }",ours="return { count = 1 }",theirs="return { count = 2 }"},
	},
	mergeFile={path="Model.lua",detail="Needs a choice",conflict=true,
		base="return { count = 0 }",ours="return { count = 1 }",theirs="return { count = 2 }"},
	mergeDraft="return { count = 1 }",
}
local mergePanel = xml.describeFile("apps/studio/views/panels/Git.etlua", mergeData).source
for _, action in ipairs({"reviewMerge", "selectMergeFile", "resolveMerge_ours", "resolveMerge_theirs",
	"resolveMerge_delete", "editMergeText", "resolveMerge_manual", "commitMerge"}) do
	t.expect(mergePanel:find('action="' .. action .. '"', 1, true) or mergePanel:find('onChange="' .. action .. '"', 1, true)
		or mergePanel:find('onSelect="' .. action .. '"', 1, true),
		"merge review renders " .. action)
end
t.expect(mergePanel:find("return { count = 0 }", 1, true) and mergePanel:find("return { count = 1 }", 1, true)
	and mergePanel:find("return { count = 2 }", 1, true), "merge review shows base and both sides")
t.expect(mergePanel:find("conflict(s) remaining", 1, true) and mergePanel:find("Commit Merge and Run…", 1, true),
	"merge approval is gated by the remaining conflict count")
mergeData.mergeFile = mergeData.mergeFiles[1]
local autoMergePanel = xml.describeFile("apps/studio/views/panels/Git.etlua", mergeData).source
t.expect(autoMergePanel:find("Automatically merged result", 1, true), "merge review also shows clean auto-merged files")

local sheet = xml.describeFile("apps/studio/views/sheets/SourceControl.etlua", {data = base, actions = {}}).source
t.expect(sheet:find('id="history"', 1, true), "the iPhone source control sheet shares the Git panel")
local phone = xml.describeFile("apps/studio/views/sections/PhoneWorkspace.etlua", {
	projectTitle = "Notes", tint = "systemBlue", title = "Ready", detail = "Open conversation",
	busy = false, pending = false, failed = false,
}).source
t.expect(phone:find('accessibilityLabel="Source Control" action="showSourceControl"', 1, true),
	"iPhone source control is directly discoverable outside the agent conversation")
local conversationMenu = xml.describeFile("apps/studio/views/sheets/ConversationShell.etlua", {
	project = {title="Notes", icon="folder"}, modelId="openrouter/free", projects={}, actions={},
}).source
t.expect(conversationMenu:find('title="Source Control…"', 1, true), "the project menu also opens Source Control")

local SourceControl = require("apps.studio.controllers.SourceControlController")
local status = {}
local sourceControl = SourceControl.new({
	chat = {agent = {busy = false, pending = nil}},
	status = nil,
})
sourceControl.session = {workspace = {drafts = { ["demo/playground/Controller.lua"] = "draft" }}}
sourceControl.versions = {repo = {status = function() return {} end}}
t.expect(not sourceControl:isClean(), "branch and restore actions refuse editor drafts")
sourceControl.session.workspace.drafts = {}
sourceControl.versions.repo.status = function() return {{path="Controller.lua", worktree="modified"}} end
t.expect(not sourceControl:isClean(), "branch and restore actions refuse a dirty Git worktree")
sourceControl.versions.repo.status = function() return {} end
t.expect(sourceControl:isClean(), "clean sessions may use guarded source control operations")

local Store = require("apps.studio.Store")
local DataModel = require("data.model")
local confirmation, switches, applies = nil, 0, 0
local session = {workspace = {drafts = {}}}
local versions = {
	repo = {status = function() return {} end},
	branches = function() return {{name="main",current=true},{name="feature/current",current=false}} end,
	switchBranch = function(_, name) switches = switches + 1; t.assertEqual(name,"feature/current","the selected branch value is passed through"); return true end,
	remoteReview = function(_, branch) return {branch=branch,relation="remote",valid=true,remoteId="1234567890",shortId="1234567",summary="Incoming screen"} end,
	applyRemoteReview = function(_, review) applies = applies + 1; t.assertEqual(review.remoteId,"1234567890","apply is bound to the reviewed checkpoint"); return true end,
}
local root = {
	store = Store(), chat = {agent={busy=false,pending=nil}}, github={busy=false,service={
		applyRemote = function(_, repo, review) return repo:applyRemoteReview(review) end,
	}},
	versions=versions, session=session,
	ns = {confirm = function(props) confirmation = props; return true end},
	render = function() end, reloadProjectSession = function() return true end,
}
local guarded = SourceControl.new(root)
guarded:bind(versions, session)
guarded:confirmSwitch("feature/current")
t.expect(confirmation.title:find("run it",1,true), "branch approval says it will run local source")
session.workspace.drafts["demo/playground/Model.lua"] = "new draft"
confirmation.action()
t.assertEqual(switches,0,"a stale branch approval cannot discard a new draft")
session.workspace.drafts = {}
guarded:confirmSwitch("feature/current")
confirmation.action()
t.assertEqual(switches,1,"approved branch switch uses the selected current branch name")

guarded.remoteReview = versions:remoteReview("main")
guarded:applyRemote()
t.expect(confirmation.title:find("Apply and run",1,true), "pull approval names applying and running reviewed source")
t.expect(confirmation.message:find("1234567",1,true), "pull approval identifies the reviewed checkpoint")
session.workspace.drafts["demo/playground/Controller.lua"] = "new draft"
confirmation.action()
t.assertEqual(applies,0,"a stale pull approval cannot overwrite a new draft")
session.workspace.drafts = {}
guarded.remoteReview = versions:remoteReview("main")
guarded:applyRemote()
confirmation.action()
t.assertEqual(applies,1,"confirmed pull applies exactly the reviewed GitHub checkpoint")

local mergeApplies, mergeConfirmation = 0, nil
versions.mergeReview = function(_, branch)
	t.assertEqual(branch, "main", "merge review uses the selected remote branch")
	return {branch="main", baseId="base", oursOid="local", theirsOid="remote",
		files={{path="Model.lua",status="M",content="return { count = 3 }"}},
		conflicts={{path="Model.lua",status="C",base="base",ours="local",theirs="remote"}}}
end
versions.applyMerge = function(_, review, resolutions)
	mergeApplies = mergeApplies + 1
	t.assertEqual(review.oursOid,"local","merge commit is pinned to the reviewed local head")
	t.assertEqual(resolutions["Model.lua"],"theirs","the explicit per-file resolution reaches the service")
	return true
end
root.ns.confirm = function(props) mergeConfirmation = props; return true end
root.commitStatus = nil
local merging = SourceControl.new(root)
merging:bind(versions, session)
merging.remoteReview = {branch="main",relation="diverged"}
t.expect(merging:reviewMerge(), "diverged branches can open a merge review")
local mergePresentation = merging:presentation()
t.assertEqual(mergePresentation.mergeRemaining,1,"the review counts unresolved files")
t.expect(mergePresentation.mergeReady == false,"unresolved conflicts prevent approval")
merging:commitMerge()
t.assertEqual(mergeApplies,0,"merge is not committed while conflicts remain")
merging.mergeSelectedPath="Model.lua"
merging:resolveMerge("theirs")
mergePresentation = merging:presentation()
t.assertEqual(mergePresentation.mergeRemaining,0,"choosing a version resolves that file")
t.expect(mergePresentation.mergeReady,"all resolved files enable explicit confirmation")
merging:commitMerge()
t.expect(mergeConfirmation.title:find("Commit merge and run",1,true),"merge confirmation says it will commit and run")
t.expect(mergeConfirmation.message:find("does not publish",1,true),"merge confirmation says it will not push")
mergeConfirmation.action()
t.assertEqual(mergeApplies,1,"confirm creates one reviewed merge commit")

merging.remoteReview = {branch="main",relation="diverged"}
merging:reviewMerge()
merging.mergeSelectedPath="Model.lua"
merging:resolveMerge("theirs")
local retainedReview = merging.mergeReview
versions.applyMerge = function() return nil, "The branches changed; review the merge again" end
merging:commitMerge()
mergeConfirmation.action()
t.assertEqual(merging.mergeReview,retainedReview,"a rejected merge keeps the pinned review available")
t.assertEqual(merging.mergeResolutions["Model.lua"],"theirs","a rejected merge keeps the user's per-file resolution")
t.expect(root.status:find("Merge was not committed",1,true),"a failed merge clearly reports that no commit was created")

versions.applyMerge = function() return "abcdef0123456789" end
root.reloadProjectSession = function() return nil, "Preview validation failed" end
merging:commitMerge()
mergeConfirmation.action()
t.assertEqual(merging.mergeReview,nil,"a committed merge cannot be applied a second time after reload failure")
t.expect(root.status:find("Merge committed locally abcdef0",1,true),"a preview reload failure identifies the already-created local commit")
t.expect(root.status:find("Preview validation failed",1,true),"a preview reload failure includes its cause")
t.expect(not root.status:find("Could not commit merge",1,true),"reload failure is not misreported as a failed commit")

local CloneController = require("apps.studio.controllers.CloneController")
local cloneConfirmation, cloneCalls, opened, canceled = nil, 0, nil, 0
local cloneReview = {branch="main",remoteId="0123456789",shortId="0123456",summary="Starter",
	files={{path="init.lua",status="A",content="return {}\n"}}, cancel=function() canceled=canceled+1 end}
local cloneRoot = {
	store=Store(), actions=setmetatable({}, {__index=function() return function() end end}),
	device={github={credentials={read=function() return nil end}}},
	chat={agent={busy=false,pending=nil}},
	catalog={
		reviewClone=function(_, url, branch, token, done)
			t.assertEqual(url,"https://github.com/octocat/demo.git","clone builds the selected repository URL")
			t.assertEqual(branch,"main","clone fetches the selected branch")
			t.assertEqual(token,nil,"public clone does not require a GitHub token")
			done(cloneReview)
			return function() end
		end,
		clone=function(_, review, name, done)
			cloneCalls=cloneCalls+1
			t.assertEqual(review,cloneReview,"clone uses the reviewed source")
			t.assertEqual(name,"DemoCopy","clone writes to the chosen local project name")
			done({id=name})
			return true
		end,
		list=function() return {{id="DemoCopy"}} end,
	},
	ns={confirm=function(props) cloneConfirmation=props; return true end},
	sheets={update=function() end},
	showSheet=function(self, kind, data) self.sheetKind=kind; self.sheetData=data end,
	closeSheet=function(self) self.clone:cancelReview(); self.sheetKind=nil end,
	openProject=function(_, id) opened=id; return true end,
	render=function() end,
}
DataModel.bind(cloneRoot.store)
cloneRoot.clone=CloneController.new(cloneRoot)
cloneRoot.github={deviceCode=nil,browserSignIn=function() return true end}
cloneRoot.clone:show()
cloneRoot.clone:edit("owner","octocat")
cloneRoot.clone:edit("repository","demo")
cloneRoot.clone:edit("projectName","DemoCopy")
cloneRoot.clone:reviewSource()
t.expect(cloneRoot.sheetData.review ~= nil,"clone source review remains on the sheet")
t.assertEqual(cloneCalls,0,"reviewing source does not create a project")
cloneRoot.clone:confirm()
t.assertEqual(cloneCalls,0,"clone waits for the native confirmation")
t.expect(cloneConfirmation.title:find("Clone and run",1,true),"clone confirmation says it will run the selected source")
t.expect(cloneConfirmation.message:find("executes the project on this device",1,true),"clone confirmation explains local source execution")
t.assertEqual(cloneConfirmation.destructive,"Clone and Run","the approval action explicitly names running the project")
cloneConfirmation.action()
t.assertEqual(cloneCalls,1,"confirmation clones once")
t.assertEqual(opened,"DemoCopy","confirmed clone opens the new project")
t.assertEqual(canceled,1,"temporary review source is cleaned after cloning")

os.exit(t.summary() and 0 or 1)
