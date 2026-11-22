import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:audioplayers/audioplayers.dart';
import 'api_service.dart';

class TableCleaningAuditDialog extends StatefulWidget {
  final Map<String, dynamic> task;
  final String? branchId;
  final VoidCallback? onCompleted;

  const TableCleaningAuditDialog({
    super.key,
    required this.task,
    this.branchId,
    this.onCompleted,
  });

  static Future<void> show(
    BuildContext context, {
    required Map<String, dynamic> task,
    String? branchId,
    VoidCallback? onCompleted,
  }) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => TableCleaningAuditDialog(
        task: task,
        branchId: branchId,
        onCompleted: onCompleted,
      ),
    );
  }

  @override
  State<TableCleaningAuditDialog> createState() => _TableCleaningAuditDialogState();
}

class _TableCleaningAuditDialogState extends State<TableCleaningAuditDialog> {
  final ImagePicker _picker = ImagePicker();
  final List<File> _capturedImages = [];
  final TextEditingController _notesController = TextEditingController();
  AudioPlayer? _alertPlayer;
  bool _isSubmitting = false;
  String _uploadStatus = '';

  String get _taskTitle => widget.task['title']?.toString() ?? 'Table Cleaning Audit';
  String get _taskId => widget.task['id']?.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _playAlarmSound();
  }

  Future<void> _playAlarmSound() async {
    try {
      _alertPlayer = AudioPlayer();
      await _alertPlayer?.setReleaseMode(ReleaseMode.loop);
      await _alertPlayer?.play(AssetSource('sounds/cleaning_alarm.wav'));
    } catch (e) {
      debugPrint('Error playing table cleaning alarm siren sound: $e');
      try {
        await _alertPlayer?.play(AssetSource('sounds/alert.wav'));
      } catch (_) {}
    }
  }

  Future<void> _takePhoto() async {
    try {
      _alertPlayer?.stop();
      final XFile? file = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (file != null) {
        setState(() {
          _capturedImages.add(File(file.path));
        });
      }
    } catch (e) {
      debugPrint('Camera error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('கேமரா பிழை / Camera error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _submitAudit() async {
    _alertPlayer?.stop();
    if (_capturedImages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('குறைந்தது 1 புகைப்படம் எடுக்க வேண்டும்! / Please capture at least 1 table photo!'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
      _uploadStatus = 'டேபிள் புகைப்படங்கள் பதிவேற்றப்படுகின்றன...';
    });

    try {
      final res = await ApiService.instance.submitTaskPhotoAudit(
        taskId: _taskId,
        imageFiles: _capturedImages,
        notes: _notesController.text.trim(),
        role: 'waiter',
        branchId: widget.branchId,
        onProgress: (current, total) {
          if (mounted) {
            setState(() {
              _uploadStatus = 'புகைப்படம் $current / $total பதிவேற்றப்படுகிறது...';
            });
          }
        },
      );

      if (res['success'] == true) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('✅ டேபிள் கிளீனிங் ஆய்வு வெற்றிகரமாக அனுப்பப்பட்டது!'),
              backgroundColor: Colors.green,
              duration: Duration(seconds: 3),
            ),
          );
          Navigator.of(context).pop();
          widget.onCompleted?.call();
        }
      } else {
        throw Exception(res['message'] ?? 'சமர்ப்பிக்க முடியவில்லை');
      }
    } catch (e) {
      debugPrint('Error submitting table audit: $e');
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _uploadStatus = '';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('பிழை / Failed: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _alertPlayer?.stop();
    _alertPlayer?.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 550, maxHeight: 720),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFFE11D48), Color(0xFFBE123C)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(20),
                    topRight: Radius.circular(20),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.table_restaurant,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '🚨 Table Cleaning Audit',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Mandatory Dining Table Inspection',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Tamil Instruction Banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                color: const Color(0xFFFFF1F2),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, color: Color(0xFFE11D48), size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'டேபிள்கள் சுத்தமாக உள்ளதா என ஆய்வு செய்து உடனே போட்டோ எடுத்து பதிவேற்றவும்.',
                        style: TextStyle(
                          color: Colors.red.shade900,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Body content
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Photo capture section
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              'டேபிள் புகைப்படங்கள் (${_capturedImages.length})',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: _isSubmitting ? null : _takePhoto,
                            icon: const Icon(Icons.camera_alt, size: 18),
                            label: const Text('Add Photo', style: TextStyle(fontSize: 12)),
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFFE11D48),
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      if (_capturedImages.isEmpty)
                        InkWell(
                          onTap: _takePhoto,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade50,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.red.shade200,
                                width: 1.5,
                                style: BorderStyle.solid,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(Icons.add_a_photo_outlined, size: 40, color: Colors.red.shade400),
                                const SizedBox(height: 8),
                                const Text(
                                  'டேபிள் போட்டோ எடுக்க இங்கே கிளிக் செய்யவும்',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: Color(0xFF1E293B),
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Dining Tables, Chairs & Floor Cleanliness Photo Proof',
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                            childAspectRatio: 1.0,
                          ),
                          itemCount: _capturedImages.length + 1,
                          itemBuilder: (context, index) {
                            if (index == _capturedImages.length) {
                              return InkWell(
                                onTap: _takePhoto,
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.grey.shade100,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.grey.shade300, style: BorderStyle.solid),
                                  ),
                                  child: const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.add_a_photo, color: Colors.grey, size: 24),
                                      SizedBox(height: 4),
                                      Text('Add More', style: TextStyle(fontSize: 10, color: Colors.grey)),
                                    ],
                                  ),
                                ),
                              );
                            }

                            final file = _capturedImages[index];
                            return Stack(
                              clipBehavior: Clip.antiAlias,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(
                                    file,
                                    fit: BoxFit.cover,
                                    width: double.infinity,
                                    height: double.infinity,
                                  ),
                                ),
                                Positioned(
                                  top: 4,
                                  right: 4,
                                  child: GestureDetector(
                                    onTap: () {
                                      setState(() {
                                        _capturedImages.removeAt(index);
                                      });
                                    },
                                    child: Container(
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      padding: const EdgeInsets.all(3),
                                      child: const Icon(Icons.close, color: Colors.white, size: 14),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),

                      const SizedBox(height: 16),

                      // Notes input
                      const Text(
                        'குறிப்புகள் / Table Notes (Optional)',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _notesController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText: 'எ.கா: டேபிள் 1 முதல் 8 வரை சுத்தம் செய்யப்பட்டது...',
                          hintStyle: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.all(10),
                        ),
                      ),

                      if (_uploadStatus.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _uploadStatus,
                                style: const TextStyle(fontSize: 11, color: Colors.indigo, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Action Buttons
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.grey.shade50,
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(20),
                    bottomRight: Radius.circular(20),
                  ),
                  border: Border(top: BorderSide(color: Colors.grey.shade200)),
                ),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _isSubmitting ? null : _submitAudit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE11D48),
                      foregroundColor: Colors.white,
                      elevation: 2,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: _isSubmitting
                        ? const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                              ),
                              SizedBox(width: 10),
                              Text('சமர்ப்பிக்கப்படுகிறது... (Submitting...)'),
                            ],
                          )
                        : Text(
                            'போட்டோ சமர்ப்பி (${_capturedImages.length} Photos)',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
