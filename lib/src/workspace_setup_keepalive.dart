part of '../main.dart';

class _WorkspaceSetupKeepAlive extends StatefulWidget {
  const _WorkspaceSetupKeepAlive({required this.child});

  final Widget child;

  @override
  State<_WorkspaceSetupKeepAlive> createState() =>
      _WorkspaceSetupKeepAliveState();
}

class _WorkspaceSetupKeepAliveState extends State<_WorkspaceSetupKeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
