# Getting Started With Git

To keep track of changes in the codebase, we use Git. Git is a version control system that allows multiple devs to work together on the same codebase without overwriting each other's changes. It will also allow us to revert to previous version of the codebase if we make a mistake.

## Setting Up Git

Go to the git repo, click the green "Code" button, and copy the URL / SSH. Then, in your terminal, run the following command to clone the repo:

```bash
git clone <repo-url>
```

This will create a local copy of the repo on your machine. You can then navigate into the repo directory and start working on the code.

## What is a Commit?

A commit is a small change to the codebase. It can be a new feature, bug fix, or any other change like just updating documentation. Each commit has its own unique ID, which allows the program to track changes and revert to previous versions if needed. It also allows you to see who worked on what and when.

To make a commit, you first need to stage the changes you want to include in the commit. You can do this by running the following command:

```bash
git add <file-name>
```

This will stage the changes in the specified file. You can also stage all changes by running:

```bash
git add .
```

You can then commit the changes by running:

```bash
git commit -m "Commit message"
```

The commit message should be a short description of the changes you made. Now if you run:

```bash
git log
```

You will see a list of all the commits made to the repo, along with their unique IDs and commit messages.

## Pushing Changes

After you have made a commit, you can push the changes to the remote repo by running:

```bash
git push origin <branch-name>
# or
git push # usually will work if you are on the main branch
```

Now your changes are saved to the remote repo and can be accessed by other devs.

## Pulling Changes

When another person makes a change and pushed it to the remote repo, you can pull the changes to your local repo by running:

```bash
git pull origin <branch-name>
# or
git pull # usually will work if you are on the main branch
```

## Branches

After you have figured out what issue from github you want to work on, you should create a new branch for that issue. In the issue's window of Github, click the "Create a branch" button. This will create a new branch for you to work on. You can then switch to that branch by running:

```bash
git fetch
git checkout <branch-name>
```

Now you can make changes to the codebase without affecting the main branch. When you are done with your changes, you can push the branch to the remote repo by running:

```bash
git push origin <branch-name>
```

## Merging Changes

When you are done with your changes and want to merge them into the main branch, you can create a pull request on Github. This will allow other devs to review your changes and approve them before they are merged into the main branch. Once the pull request is approved, you can merge the changes into the main branch by clicking the "Merge pull request" button.

Navigate to the branch you want to merge into on github, and click the "New pull request" button. This will create a new pull request for you to review and merge the changes.

Merges can be complicated and sometimes require manual intervention. If you are having trouble merging, please reach out Aiden for help.
